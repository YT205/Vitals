import SwiftUI
import WatchKit

/// The workout page. Idle: pick one of the phone's workouts. Running: three
/// horizontal pages -- overall metrics, the current set (with the full plan
/// below it), and the system Now Playing controls for whatever's on (Spotify
/// included).
struct WatchWorkoutView: View {
    private var manager: WatchWorkoutManager { .shared }
    private var sync: WatchSyncService { .shared }

    // While a workout runs, WatchRootView shows ActiveWorkoutPages instead.
    var body: some View {
        templatePicker
    }

    /// Workouts are planned on the phone; the watch just starts them.
    private var templatePicker: some View {
        NavigationStack {
            Group {
                if sync.templates.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone.and.arrow.forward")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Text("Create workouts in the iPhone app and they appear here.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                        Button {
                            sync.requestTemplates()
                        } label: {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                                .font(.caption2)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 6)
                } else {
                    List {
                        ForEach(sync.templates) { template in
                            Button {
                                Task {
                                    await manager.startWorkout(template: template)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(template.name)
                                        .font(.callout.weight(.medium))
                                        .lineLimit(2)
                                    Text(summary(for: template))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }

                    }
                    .listStyle(.carousel)
                }
            }
            .navigationTitle("Workout")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        sync.requestTemplates()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    .accessibilityLabel("Sync workouts from iPhone")
                }
            }
        }
    }

    private func summary(for template: SyncTemplate) -> String {
        let sets = template.items.reduce(0) { $0 + $1.sets.count }
        return "\(template.items.count) exercises · \(sets) sets"
    }
}

// MARK: - Active workout

/// The whole screen while a workout runs (the app's other pages are hidden
/// so there's one swipe layer): totals · current set · music.
struct ActiveWorkoutPages: View {
    @State private var selectedPage = Self.initialPage
    /// What to do once the finish sheet has closed (never mid-dismiss).
    @State private var pendingFinish: FinishChoice?

    private var manager: WatchWorkoutManager { .shared }

    private static var initialPage: Int {
        #if DEBUG
        if WatchScreenshot.mode == "metrics" { return 0 }
        #endif
        return 1
    }

    var body: some View {
        TabView(selection: $selectedPage) {
            MetricsPage()
                .tag(0)
            CurrentSetPage()
                .tag(1)
            NowPlayingView()
                .tag(2)
        }
        .tabViewStyle(.page)
        .sheet(
            isPresented: Binding(
                get: { manager.finishPromptShown },
                set: { manager.finishPromptShown = $0 }
            ),
            onDismiss: {
                guard let choice = pendingFinish else { return }
                pendingFinish = nil
                Task {
                    switch choice {
                    case .save(let effort): await manager.finishWorkout(effortScore: effort)
                    case .discard: await manager.discardWorkout()
                    }
                }
            }
        ) {
            FinishWorkoutSheet { choice in
                pendingFinish = choice
                manager.finishPromptShown = false
            }
        }
    }
}

enum FinishChoice {
    case save(effort: Int)
    case discard
}

/// Overall workout metrics, plus Pause and End.
private struct MetricsPage: View {
    @Environment(AppSettings.self) private var settings

    private var manager: WatchWorkoutManager { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(manager.isPaused ? "Paused" : manager.elapsedText)
                    .font(.system(.title2, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.yellow)
            }

            metricRow(
                icon: "heart.fill", tint: .red,
                value: manager.heartRate > 0 ? "\(Int(manager.heartRate.rounded()))" : "--",
                unit: "BPM"
            )
            metricRow(
                icon: "flame.fill", tint: .orange,
                value: "\(Int(manager.activeEnergy.rounded()))",
                unit: "KCAL"
            )
            metricRow(
                icon: "scalemass.fill", tint: .cyan,
                value: settings.formattedWeight(fromKilograms: manager.totalVolumeKg),
                unit: ""
            )
            metricRow(
                icon: "checkmark.circle", tint: .green,
                value: "\(manager.doneCount)/\(manager.sets.count)",
                unit: "SETS"
            )

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Button {
                    manager.isPaused ? manager.resume() : manager.pause()
                } label: {
                    Image(systemName: manager.isPaused ? "play.fill" : "pause.fill")
                        .frame(maxWidth: .infinity)
                }
                .tint(.yellow)
                .accessibilityLabel(manager.isPaused ? "Resume workout" : "Pause workout")

                Button {
                    manager.finishPromptShown = true
                } label: {
                    Image(systemName: "xmark")
                        .frame(maxWidth: .infinity)
                }
                .tint(.red)
                .accessibilityLabel("End workout")
            }
            .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
    }

    private func metricRow(icon: String, tint: Color, value: String, unit: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(tint)
            Text(value)
                .font(.body.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if !unit.isEmpty {
                Text(unit)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// The current set (dial and controls side by side), then a compact list of
/// exercises: tap one to do it next.
private struct CurrentSetPage: View {
    @Environment(AppSettings.self) private var settings

    private var manager: WatchWorkoutManager { .shared }

    @State private var editingSet: WatchWorkoutManager.PerformedSet?
    /// Finished exercises opened to fix a number.
    @State private var expanded: Set<String> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    if manager.isPaused {
                        pausedBanner
                    }
                    currentSetCard
                    exerciseList
                        .id("exercises")
                }
            }
            #if DEBUG
            .task {
                if WatchScreenshot.mode == "list" {
                    try? await Task.sleep(for: .seconds(1))
                    proxy.scrollTo("exercises", anchor: .top)
                }
            }
            #endif
        }
        .sheet(item: $editingSet) { target in
            EditSetSheet(target: target)
        }
    }

    private var pausedBanner: some View {
        Button {
            manager.resume()
        } label: {
            Label("Paused · Resume", systemImage: "play.fill")
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .tint(.yellow)
    }

    // MARK: Current set

    @ViewBuilder
    private var currentSetCard: some View {
        if manager.allDone {
            VStack(spacing: 6) {
                Label("All sets done", systemImage: "checkmark.circle.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Button {
                    manager.finishPromptShown = true
                } label: {
                    Label("Finish", systemImage: "flag.checkered")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        } else if let current = manager.currentSet {
            VStack(spacing: 4) {
                HStack(spacing: 4) {
                    if current.countingMode != .off {
                        Image(systemName: current.countingMode.systemImage)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(current.exerciseName)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.9)
                }
                .multilineTextAlignment(.center)

                // Tap the numbers to fix them.
                Button {
                    editingSet = current
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(weightText(current.weightKg))
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                        Text(settings.weightUnit.label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("× \(current.reps)")
                            .font(.title3.weight(.medium))
                        if let goal = goalText(current) {
                            Text(goal)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(current.goalWeightKg != nil ? Color.orange : Color.accentColor)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit set \(current.setNumber)")

                HStack(spacing: 8) {
                    dial
                    controls
                }

                setPositionBar
            }
        }
    }

    private var dial: some View {
        ZStack {
            ProgressRing(progress: manager.dialProgress, lineWidth: 5, tint: manager.dialTint)
            VStack(spacing: 0) {
                Text(manager.dialText)
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(manager.phase == .overtime ? .orange : .primary)
                Text(manager.dialCaption)
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 50, height: 50)
    }

    @ViewBuilder
    private var controls: some View {
        switch manager.phase {
        case .idle:
            Button {
                manager.startSet()
            } label: {
                Label("Start", systemImage: "play.fill")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            // Double tap (thumb + index finger) starts the set.
            .handGestureShortcut(.primaryAction)
        case .set:
            Button {
                manager.endSet()
            } label: {
                Label("End", systemImage: "stop.fill")
                    .frame(maxWidth: .infinity, minHeight: 36)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
        case .rest, .overtime:
            VStack(spacing: 4) {
                Button {
                    manager.startSet()
                } label: {
                    Image(systemName: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .handGestureShortcut(.primaryAction)
                Button("Skip") { manager.skipRest() }
                    .font(.caption2)
                    .buttonStyle(.bordered)
            }
        }
    }

    private var setPositionBar: some View {
        let exerciseSets = manager.currentExerciseSets
        let currentID = manager.currentSet?.id
        return HStack(spacing: 3) {
            ForEach(exerciseSets) { planSet in
                Capsule()
                    .fill(
                        planSet.isDone
                            ? Color.green
                            : (planSet.id == currentID ? Color.accentColor : Color.gray.opacity(0.3))
                    )
                    .frame(height: 3)
            }
        }
        .padding(.horizontal, 8)
    }

    // MARK: Exercise list

    private var exerciseOrder: [String] {
        manager.sets.map(\.exerciseName).reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }
    }

    private var exerciseList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Exercises")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 4)

            ForEach(exerciseOrder, id: \.self) { name in
                exerciseCard(name)
            }
        }
        .padding(.bottom, 8)
    }

    /// One card per exercise: header (status, full name, done/total) and,
    /// for the current or an opened exercise, its sets in the same card at
    /// the same text size.
    private func exerciseCard(_ name: String) -> some View {
        let sets = manager.sets.filter { $0.exerciseName == name }
        let isCurrent = manager.currentSet?.exerciseName == name
        let allDone = sets.allSatisfy(\.isDone)
        let showSets = isCurrent || expanded.contains(name)
        let locked = manager.phase == .set && !isCurrent

        return VStack(spacing: 0) {
            Button {
                if allDone {
                    if expanded.contains(name) { expanded.remove(name) } else { expanded.insert(name) }
                } else if !isCurrent {
                    manager.jump(toExercise: name)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: allDone ? "checkmark.circle.fill" : (isCurrent ? "arrow.right.circle.fill" : "circle"))
                        .foregroundStyle(allDone ? Color.green : (isCurrent ? Color.accentColor : Color.secondary))
                    Text(name)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 2)
                    Text("\(sets.filter(\.isDone).count)/\(sets.count)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // No switching mid-set.
            .disabled(locked)

            if showSets {
                ForEach(sets) { planSet in
                    Divider().padding(.leading, 10)
                    setRow(planSet, isNext: planSet.id == manager.currentSet?.id)
                }
            }
        }
        .background(
            isCurrent ? Color.accentColor.opacity(0.18) : Color.white.opacity(0.1),
            in: .rect(cornerRadius: 12)
        )
        .opacity(locked ? 0.5 : 1)
    }

    private func setRow(_ planSet: WatchWorkoutManager.PerformedSet, isNext: Bool) -> some View {
        Button {
            editingSet = planSet
        } label: {
            HStack(spacing: 8) {
                Text("\(planSet.setNumber)")
                    .foregroundStyle(.secondary)
                    .frame(width: 14, alignment: .leading)
                Text("\(weightText(planSet.weightKg)) × \(planSet.reps)")
                    .monospacedDigit()
                    .fontWeight(isNext ? .semibold : .regular)
                Spacer(minLength: 0)
                Image(systemName: planSet.isDone ? "checkmark" : "pencil")
                    .font(.caption2)
                    .foregroundStyle(planSet.isDone ? Color.green : Color.secondary)
            }
            .font(.footnote)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Edit set \(planSet.setNumber) of \(planSet.exerciseName)")
    }

    // MARK: Formatting

    private func weightText(_ kg: Double) -> String {
        kg > 0
            ? settings.displayWeight(fromKilograms: kg).formatted(.number.precision(.fractionLength(0...1)))
            : "--"
    }

    /// "goal 9", or "↑ 55" on a bump day.
    private func goalText(_ set: WatchWorkoutManager.PerformedSet) -> String? {
        guard let goal = set.goalReps else { return nil }
        if let goalWeight = set.goalWeightKg {
            return "↑\(weightText(goalWeight))×\(goal)"
        }
        return "goal \(goal)"
    }
}

/// End of workout: effort, save, discard (short workouts), or cancel.
private struct FinishWorkoutSheet: View {
    let onChoice: (FinishChoice) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var effort = 5.0

    private var manager: WatchWorkoutManager { .shared }

    private var band: (label: String, color: Color) {
        switch Int(effort) {
        case 1...3: ("Easy", .green)
        case 4...6: ("Moderate", .yellow)
        case 7...8: ("Hard", .orange)
        default: ("All Out", .red)
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("\(manager.elapsedText) · \(manager.doneCount) sets")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Text("Effort")
                    .font(.caption)

                HStack(spacing: 8) {
                    Button {
                        effort = max(1, effort - 1)
                    } label: {
                        Image(systemName: "minus")
                    }
                    .buttonStyle(.bordered)
                    .frame(width: 40)

                    VStack(spacing: 0) {
                        Text("\(Int(effort))")
                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                            .foregroundStyle(band.color)
                            .contentTransition(.numericText())
                        Text(band.label)
                            .font(.caption2)
                            .foregroundStyle(band.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity)
                    // Turn the crown to set effort.
                    .focusable()
                    .digitalCrownRotation($effort, from: 1, through: 10, by: 1, sensitivity: .low)

                    Button {
                        effort = min(10, effort + 1)
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.bordered)
                    .frame(width: 40)
                }

                Button {
                    onChoice(.save(effort: Int(effort)))
                } label: {
                    Label("Save", systemImage: "checkmark")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)

                if manager.isShortWorkout {
                    Button(role: .destructive) {
                        onChoice(.discard)
                    } label: {
                        Label("Discard", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                }

                Button("Cancel") { dismiss() }
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("End Workout")
    }
}

/// Fix a weight or rep count from the wrist: +/- steppers, coarse on purpose.
private struct EditSetSheet: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    let target: WatchWorkoutManager.PerformedSet

    @State private var weightDisplay: Double = 0
    @State private var reps: Int = 0

    private var manager: WatchWorkoutManager { .shared }

    /// lb moves in 2.5s, kg in 1.25s -- typical plate jumps.
    private var weightStep: Double {
        settings.weightUnit == .pounds ? 2.5 : 1.25
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("\(target.exerciseName) · Set \(target.setNumber)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)

                stepper(
                    value: weightDisplay.formatted(.number.precision(.fractionLength(0...2))),
                    unit: settings.weightUnit.label,
                    minus: { weightDisplay = max(0, weightDisplay - weightStep) },
                    plus: { weightDisplay += weightStep }
                )

                stepper(
                    value: "\(reps)",
                    unit: "reps",
                    minus: { reps = max(0, reps - 1) },
                    plus: { reps += 1 }
                )

                Button("Save") {
                    manager.updateSet(
                        id: target.id,
                        weightKg: settings.kilograms(fromDisplayWeight: weightDisplay),
                        reps: reps
                    )
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .onAppear {
            weightDisplay = settings.displayWeight(fromKilograms: target.weightKg)
            reps = target.reps
        }
    }

    private func stepper(
        value: String,
        unit: String,
        minus: @escaping () -> Void,
        plus: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Button(action: minus) {
                Image(systemName: "minus")
            }
            .buttonStyle(.bordered)

            VStack(spacing: 0) {
                Text(value)
                    .font(.system(.body, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                Text(unit)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)

            Button(action: plus) {
                Image(systemName: "plus")
            }
            .buttonStyle(.bordered)
        }
    }
}
