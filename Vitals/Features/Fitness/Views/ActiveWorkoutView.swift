import SwiftData
import SwiftUI
import UIKit

/// The live logging screen. Every edit writes straight to SwiftData, so leaving
/// the app mid-workout loses nothing.
///
/// Deliberately minimal: no adding exercises or sets mid-workout. The plan is
/// the plan; change the template if the plan changes. Finishing (and the
/// under-10-minute discard) goes through `FinishWorkoutSheet`.
struct ActiveWorkoutView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    @Bindable var session: WorkoutSession
    /// Present when the workout came from a template, so weights can be written
    /// back on finish.
    var template: WorkoutTemplate?

    /// Shared, app-lived: the timer keeps running when this screen is popped
    /// and picks up exactly where it was on return.
    private var model: ActiveWorkoutViewModel { .shared }
    /// Live rep counting with the phone on the weight stack.
    private var counting: StackCountingService { .shared }

    @State private var showingFinishSheet = false
    /// Set by the sheet, executed in `onDismiss` -- never during dismissal.
    @State private var pendingAction: FinishAction?
    /// Completed exercises the user tapped back open.
    @State private var manuallyExpanded: Set<String> = []
    /// Weight or reps value being edited via the bottom number pad.
    @State private var padTarget: NumberPadTarget?
    /// Coach feedback after a set ("Beat last time"), auto-hides.
    @State private var coachToast: CoachToast?
    /// For per-exercise coach weight steps.
    @Query private var exercises: [Exercise]

    /// Sets grouped by exercise, in the order the exercises were added.
    private var groups: [ExerciseGroup] {
        var result: [ExerciseGroup] = []
        for entry in session.orderedSets {
            if let index = result.firstIndex(where: { $0.name == entry.exerciseName }) {
                result[index].sets.append(entry)
            } else {
                result.append(
                    ExerciseGroup(
                        name: entry.exerciseName,
                        muscleGroup: entry.muscleGroup,
                        sets: [entry]
                    )
                )
            }
        }
        return result
    }

    var body: some View {
        List {
            // Real list sections (not hand-padded cards) so they're exactly
            // as wide as the exercise tables below on every device.
            Section { headerCard }

            // Always present -- the dial changes phase instead of the bar
            // appearing and disappearing (which also caused transient
            // invalid-frame warnings during the insert/remove animation).
            // Tinted with the phase colour so it reads as its own block.
            Section { timerBar }
                .listRowBackground(
                    model.dialTint.opacity(0.14)
                        .animation(.snappy, value: model.dialTint)
                )

            ForEach(groups) { group in
                if isCollapsed(group) {
                    Section {
                        collapsedRow(group)
                            .frame(minHeight: 44)
                    }
                } else {
                    Section {
                        if let warmup = warmupText(for: group) {
                            warmupRow(warmup)
                        }
                        SetHeaderRow()
                            .listRowInsets(.vertical, 2)
                        ForEach(group.sets) { entry in
                            SetRowView(
                                entry: entry,
                                isTiming: model.isTiming(entry),
                                elapsedText: model.dialValueText,
                                onStart: {
                                    model.startSet(entry, in: session)
                                    // Stack exercises: count reps on the phone.
                                    counting.startIfStack(
                                        entry,
                                        context: context,
                                        coach: counterGoal(for: entry, in: group)
                                    )
                                },
                                // Finishing the last set folds the exercise;
                                // animate so it slides rather than snaps.
                                onFinish: {
                                    withAnimation(.snappy) {
                                        model.finishSet(entry)
                                    }
                                    showCoachFeedback(for: entry)
                                },
                                onReset: {
                                    if counting.active?.entry === entry { counting.cancel() }
                                    withAnimation(.snappy) {
                                        model.resetSet(entry)
                                    }
                                },
                                onEditWeight: {
                                    padTarget = makePadTarget(for: entry, field: .weight)
                                },
                                onEditReps: {
                                    padTarget = makePadTarget(for: entry, field: .reps)
                                },
                                goalReps: goal(for: entry, in: group)?.reps,
                                goalWeightText: goalWeightText(for: entry, in: group)
                            )
                            .swipeActions(edge: .trailing) {
                                // Swipe away sets you skipped -- anything left
                                // with data in it gets saved at finish.
                                Button(role: .destructive) {
                                    model.delete(entry, context: context)
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                            .swipeActions(edge: .leading) {
                                Button {
                                    entry.isWarmup.toggle()
                                } label: {
                                    Label(
                                        entry.isWarmup ? "Working" : "Warmup",
                                        systemImage: "flame"
                                    )
                                }
                                .tint(.orange)
                            }
                        }
                    } header: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(group.name)
                                Spacer()
                                if group.isComplete {
                                    Button {
                                        withAnimation(.snappy) {
                                            _ = manuallyExpanded.remove(group.name)
                                        }
                                    } label: {
                                        Label("Collapse", systemImage: "chevron.up")
                                            .font(.caption2)
                                    }
                                } else if let alternate = model.alternateName(
                                    forGroup: group.name,
                                    template: template
                                ) {
                                    // Swap to the paired exercise: undone sets
                                    // become the other variant's plan.
                                    Button {
                                        withAnimation(.snappy) {
                                            model.swapExercise(
                                                groupName: group.name,
                                                in: session,
                                                template: template,
                                                context: context
                                            )
                                        }
                                    } label: {
                                        Label(alternate, systemImage: "arrow.left.arrow.right")
                                            .font(.caption2)
                                            .lineLimit(1)
                                    }
                                } else {
                                    Text(group.muscleGroup.label)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            if !group.isComplete, let advice = advice(for: group) {
                                coachLine(advice, group: group)
                            }
                        }
                    }
                }
            }

            if let error = model.saveError {
                Section {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
        }
        .listStyle(.insetGrouped)
        // Column titles and the warm-up line can be shorter than 44pt.
        .environment(\.defaultMinListRowHeight, 24)
        .navigationTitle(session.title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(model.isSaving)
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if model.isSaving {
                    ProgressView()
                } else {
                    Button("Finish") { showingFinishSheet = true }
                        .fontWeight(.semibold)
                }
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { hideKeyboard() }
            }
        }
        .sheet(isPresented: $showingFinishSheet, onDismiss: handlePendingAction) {
            FinishWorkoutSheet(session: session, coachSummary: coachSummary) { action in
                pendingAction = action
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = coachToast {
                CoachToastView(toast: toast)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .fullScreenCover(
            isPresented: Binding(
                get: { counting.isCounting },
                set: { if !$0 { counting.cancel() } }
            ),
            onDismiss: applyCountedReps
        ) {
            StackCountingView()
        }
        .sheet(item: $padTarget) { target in
            // .id forces fresh sheet state per target. Without it, SwiftUI
            // reuses the sheet's @State across presentations and the pad
            // keeps editing the FIRST cell it ever showed -- the "always
            // says Set 1" / "copy-down does nothing" bug.
            NumberPadSheet(target: target)
                .id(target.id)
        }
        // Live-ish heart rate for the duration of the workout. The task is
        // cancelled automatically when this screen goes away.
        .task { await model.pollHeartRate() }
    }

    // MARK: - Header

    private var headerCard: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    StatBlock(
                        value: session.formattedDuration,
                        caption: "Duration"
                    )
                }
                StatBlock(
                    value: liveSetTimeText,
                    caption: "In Set"
                )
                StatBlock(
                    value: settings.formattedWeight(fromKilograms: session.totalVolumeKg),
                    caption: "Volume"
                )
                StatBlock(
                    value: "\(session.completedSets.count)",
                    caption: "Sets"
                )
            }

            Divider()

            HStack(spacing: 6) {
                Image(systemName: "heart.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse, isActive: model.heartRate != nil)

                if let heartRate = model.heartRate {
                    Text("\(Int(heartRate.bpm.rounded())) BPM")
                        .font(.footnote.weight(.semibold))
                        .contentTransition(.numericText())
                    Text("· \(heartRate.date.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    Text("No heart rate yet")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Spacer()
            }
        }
        .padding(.vertical, 6)
    }

    /// Saved set time plus the live clock if a set is running.
    private var liveSetTimeText: String {
        let total = session.totalSetSeconds + Double(model.setElapsed)
        return WorkoutSession.formatMinutesSeconds(total)
    }

    /// The persistent dial. Idle grey, filling while lifting, draining blue
    /// during rest, orange counting up once the planned rest is spent.
    private var timerBar: some View {
        HStack(spacing: 14) {
            ProgressRing(progress: model.dialProgress, lineWidth: 5, tint: model.dialTint)
                .frame(width: 34, height: 34)
                .animation(.snappy, value: model.dialTint)

            VStack(alignment: .leading, spacing: 1) {
                Text(model.dialValueText)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .foregroundStyle(model.phase == .overtime ? model.dialTint : .primary)
                Text(model.dialCaption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if model.phase == .rest {
                Button("+30s") { model.addRest(seconds: 30) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            if model.phase == .rest || model.phase == .overtime {
                Button("Skip") { model.skipRest() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - Collapsed exercises

    /// A finished exercise folds to one row (tap to reopen). Order preserved.
    private func isCollapsed(_ group: ExerciseGroup) -> Bool {
        group.isComplete && !manuallyExpanded.contains(group.name)
    }

    private func collapsedRow(_ group: ExerciseGroup) -> some View {
        Button {
            withAnimation(.snappy) {
                _ = manuallyExpanded.insert(group.name)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    Text(group.summary(using: settings))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.down")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - Actions

    /// Runs after the finish sheet has fully dismissed. Doing the work here --
    /// not in the sheet's buttons -- is what fixes the discard freeze: the
    /// session is never deleted while a presentation is mid-flight.
    private func handlePendingAction() {
        guard let action = pendingAction else { return }
        pendingAction = nil

        switch action {
        case .save(let effortScore, let updatePlan):
            Task {
                await model.finish(
                    session: session,
                    template: template,
                    effortScore: effortScore,
                    updatePlan: updatePlan,
                    context: context
                )
                dismiss()
            }
        case .discard:
            dismiss()
            model.discardAfterDismiss(session: session, context: context)
        }
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }

    // MARK: - Number pad chaining

    private enum PadField { case weight, reps }

    /// One editable cell, wired so Next walks weight -> reps -> next set,
    /// crossing into the next exercise, and Copy Down fills the remaining
    /// sets of the same exercise.
    // MARK: - Warm-up

    /// "Warm-up · 25 × 5–8 · 40 × 3–5": 50% and 75% of set 1's weight,
    /// rounded to the exercise's weight step. Shown until set 1 is done, and
    /// not when the exercise already has warm-up sets of its own.
    private func warmupText(for group: ExerciseGroup) -> String? {
        let working = group.sets.filter { !$0.isWarmup }.sorted { $0.setNumber < $1.setNumber }
        guard !group.sets.contains(where: \.isWarmup),
              let first = working.first, !first.isDone, first.weightKg > 0 else { return nil }

        let stepDisplay = max(settings.displayWeight(fromKilograms: stepKg(for: group.name)), 0.5)
        let firstDisplay = settings.displayWeight(fromKilograms: first.weightKg)
        func rounded(_ fraction: Double) -> Double {
            ((firstDisplay * fraction) / stepDisplay).rounded() * stepDisplay
        }
        let light = rounded(0.5)
        let medium = rounded(0.75)
        // Too light to bother (e.g. 10 lb dumbbells).
        guard medium > 0, medium < firstDisplay else { return nil }

        func text(_ value: Double) -> String {
            value.formatted(.number.precision(.fractionLength(0...1)))
        }
        var parts: [String] = []
        if light > 0, light < medium { parts.append("\(text(light)) × 5–8") }
        parts.append("\(text(medium)) × 3–5")
        return "Warm-up · " + parts.joined(separator: " · ") + " \(settings.weightUnit.label)"
    }

    private func warmupRow(_ text: String) -> some View {
        Label(text, systemImage: "flame")
            .font(.caption)
            .foregroundStyle(.orange)
            .listRowInsets(.vertical, 4)
            .accessibilityLabel(text.replacingOccurrences(of: "×", with: "times"))
    }

    // MARK: - Coach

    /// The plan item behind an exercise group (primary or its alternate).
    private func planItem(named name: String) -> TemplateItem? {
        for item in template?.items ?? [] {
            if item.exerciseName == name { return item }
            if let alternate = item.alternate, alternate.exerciseName == name { return alternate }
        }
        return nil
    }

    private func stepKg(for name: String) -> Double {
        CoachSupport.weightStepKg(for: name, in: exercises, settings: settings)
    }

    /// Today's coach advice, from the plan (= last time's numbers).
    private func advice(for group: ExerciseGroup) -> ProgressionCoach.Advice? {
        guard let item = planItem(named: group.name) else { return nil }
        return CoachSupport.advice(for: item, stepKg: stepKg(for: group.name), settings: settings)
    }

    private func goal(for entry: SetEntry, in group: ExerciseGroup) -> ProgressionCoach.SetTarget? {
        guard !entry.isWarmup else { return nil }
        return advice(for: group)?.target(forSet: entry.setNumber)
    }

    private func counterGoal(for entry: SetEntry, in group: ExerciseGroup) -> StackCountingService.CoachGoal? {
        guard let advice = advice(for: group), let target = goal(for: entry, in: group) else { return nil }
        return .init(goalReps: target.reps, lastReps: target.lastReps, topOfRange: advice.range.high, bump: advice.bump)
    }

    /// Only on a bump day, and only while the box still shows the old weight.
    private func goalWeightText(for entry: SetEntry, in group: ExerciseGroup) -> String? {
        guard let advice = advice(for: group), advice.bump,
              let target = goal(for: entry, in: group),
              abs(entry.weightKg - target.weightKg) > 0.01 else { return nil }
        return settings.displayWeight(fromKilograms: target.weightKg)
            .formatted(.number.precision(.fractionLength(0...1)))
    }

    /// "🎯 8–12 · one more rep each set" or "↑ go up 5 lb today", with Apply.
    private func coachLine(_ advice: ProgressionCoach.Advice, group: ExerciseGroup) -> some View {
        HStack(spacing: 6) {
            Image(systemName: advice.bump ? "arrow.up.circle.fill" : "target")
                .foregroundStyle(advice.bump ? Color.orange : Color.accentColor)
            Text(
                advice.bump
                    ? "Top of range last time · go up \(settings.formattedWeight(fromKilograms: stepKg(for: group.name))) today"
                    : "\(advice.range.label) reps · one more rep each set"
            )
            .lineLimit(2)
            Spacer(minLength: 4)
            Button("Apply") {
                withAnimation(.snappy) { applyGoals(advice, to: group) }
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .font(.caption)
        .textCase(nil)
        .foregroundStyle(.secondary)
    }

    /// Fills the remaining working sets with today's targets.
    private func applyGoals(_ advice: ProgressionCoach.Advice, to group: ExerciseGroup) {
        for entry in group.sets where !entry.isDone && !entry.isWarmup {
            guard let target = advice.target(forSet: entry.setNumber) else { continue }
            if target.weightKg > 0 { entry.weightKg = target.weightKg }
            entry.reps = target.reps
        }
        Haptics.light()
    }

    private func showCoachFeedback(for entry: SetEntry) {
        guard let group = groups.first(where: { $0.name == entry.exerciseName }),
              let advice = advice(for: group),
              let target = goal(for: entry, in: group) else { return }
        let outcome = ProgressionCoach.outcome(
            reps: entry.reps,
            weightKg: entry.weightKg,
            target: target,
            range: advice.range
        )
        let toast: CoachToast
        switch outcome {
        case .topOfRange:
            toast = CoachToast(
                icon: "arrow.up.circle.fill",
                text: "Top of range! \(entry.exerciseName) goes up next time",
                tint: .orange
            )
            Haptics.routineComplete()
        case .beatLast:
            toast = CoachToast(
                icon: "checkmark.seal.fill",
                text: "Beat last time · \(entry.reps) reps (last \(target.lastReps))",
                tint: .green
            )
            Haptics.stageComplete()
        case .matched, .short:
            return
        }
        withAnimation(.snappy) { coachToast = toast }
        let id = toast.id
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if coachToast?.id == id {
                withAnimation(.snappy) { coachToast = nil }
            }
        }
    }

    /// Finish sheet recap across exercises with a rep range.
    private var coachSummary: String? {
        var coached = 0
        var beat = 0
        var goingUp: [String] = []
        for group in groups {
            guard let advice = advice(for: group) else { continue }
            var topped = false
            for entry in group.sets where entry.isDone && !entry.isWarmup {
                guard let target = advice.target(forSet: entry.setNumber) else { continue }
                coached += 1
                switch ProgressionCoach.outcome(reps: entry.reps, weightKg: entry.weightKg, target: target, range: advice.range) {
                case .topOfRange:
                    beat += 1
                    topped = true
                case .beatLast:
                    beat += 1
                case .matched, .short:
                    break
                }
            }
            if topped { goingUp.append(group.name) }
        }
        guard coached > 0 else { return nil }
        var text = "Beat last time on \(beat) of \(coached) sets."
        if !goingUp.isEmpty {
            text += " Going up next time: " + goingUp.joined(separator: ", ") + "."
        }
        return text
    }

    /// After the stack counter closes: Done makes the count the set's reps
    /// (unless it counted nothing) and finishes into rest; Cancel Set puts
    /// the set back to not started.
    private func applyCountedReps() {
        switch counting.takeResult() {
        case .finish(let entry, let count):
            if count > 0 { entry.reps = count }
            withAnimation(.snappy) { model.finishSet(entry) }
            showCoachFeedback(for: entry)
        case .cancelSet(let entry):
            withAnimation(.snappy) { model.cancelSet(entry) }
        case nil:
            break
        }
    }

    private func makePadTarget(for entry: SetEntry, field: PadField) -> NumberPadTarget {
        NumberPadTarget(
            title: "\(entry.exerciseName) · Set \(entry.setNumber)",
            unit: field == .weight ? settings.weightUnit.label : "reps",
            allowsDecimal: field == .weight,
            initialValue: field == .weight
                ? settings.displayWeight(fromKilograms: entry.weightKg)
                : Double(entry.reps),
            step: field == .weight ? 0.5 : 1,
            onCommit: { value in
                apply(value, to: entry, field: field)
            },
            onCopyDown: { value in
                apply(value, to: entry, field: field)
                for follower in session.orderedSets
                where follower.exerciseName == entry.exerciseName
                    && follower.setNumber > entry.setNumber {
                    apply(value, to: follower, field: field)
                }
            },
            next: {
                nextPadTarget(after: entry, field: field)
            }
        )
    }

    private func apply(_ value: Double, to entry: SetEntry, field: PadField) {
        switch field {
        case .weight:
            entry.weightKg = settings.kilograms(fromDisplayWeight: value)
        case .reps:
            entry.reps = max(0, Int(value))
        }
    }

    private func nextPadTarget(after entry: SetEntry, field: PadField) -> NumberPadTarget? {
        if field == .weight {
            return makePadTarget(for: entry, field: .reps)
        }
        let ordered = session.orderedSets
        guard let index = ordered.firstIndex(where: {
            $0.persistentModelID == entry.persistentModelID
        }), index + 1 < ordered.count else { return nil }
        return makePadTarget(for: ordered[index + 1], field: .weight)
    }
}

/// Display-only grouping of one exercise's sets.
private struct ExerciseGroup: Identifiable {
    let name: String
    let muscleGroup: MuscleGroup
    var sets: [SetEntry]

    var id: String { name }

    var isComplete: Bool {
        !sets.isEmpty && sets.allSatisfy(\.isDone)
    }

    /// "3 sets · top 185 lb" for the collapsed row.
    func summary(using settings: AppSettings) -> String {
        let working = sets.filter { !$0.isWarmup }
        var parts = ["\(working.count) set\(working.count == 1 ? "" : "s")"]
        if let top = working.map(\.weightKg).max(), top > 0 {
            parts.append("top \(settings.formattedWeight(fromKilograms: top))")
        }
        return parts.joined(separator: " · ")
    }
}

/// Brief coach message after a set.
private struct CoachToast: Identifiable, Equatable {
    let id = UUID()
    let icon: String
    let text: String
    let tint: Color
}

private struct CoachToastView: View {
    let toast: CoachToast

    var body: some View {
        Label(toast.text, systemImage: toast.icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(toast.tint.gradient, in: .capsule)
            .shadow(radius: 8, y: 3)
            .padding(.horizontal)
    }
}
