import SwiftData
import SwiftUI
import UIKit

/// Create or edit a workout template ("Push Day A", "Legs", ...).
///
/// Each exercise is planned per set -- every set has its own weight and reps,
/// laid out like the live workout screen -- plus a rest time for the exercise.
struct TemplateEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    @Bindable var template: WorkoutTemplate
    /// When `true`, cancelling deletes the freshly inserted record.
    let isNew: Bool

    /// The library, for per-exercise settings (rep counting) keyed by name.
    @Query private var exercises: [Exercise]

    @State private var showingPicker = false
    @State private var showingReorder = false
    /// Weight or reps value being edited via the bottom number pad.
    @State private var padTarget: NumberPadTarget?
    /// The exercise an alternative is being picked for.
    @State private var pickingAlternateFor: TemplateItem?
    /// The exercise whose custom rep range is being edited.
    @State private var customRangeFor: TemplateItem?

    private var canSave: Bool {
        !template.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("e.g. Push Day A", text: $template.name)
                        .textInputAutocapitalization(.words)
                        .frame(minHeight: 44)
                }

                if template.items.isEmpty {
                    Section("Exercises") {
                        Text("No exercises yet.")
                            .foregroundStyle(.secondary)
                            .frame(minHeight: 44)
                    }
                } else {
                    ForEach(template.orderedItems) { item in
                        exerciseSection(item)
                    }
                }

                Section {
                    Button {
                        showingPicker = true
                    } label: {
                        Label("Add Exercises", systemImage: "plus")
                            .frame(minHeight: 44)
                    }
                }

            }
            // Lets the column-title rows be shorter than the 44pt default;
            // every other row is 44pt+ from its own content and padding.
            .environment(\.defaultMinListRowHeight, 24)
            .navigationTitle(isNew ? "New Workout" : "Edit Workout")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { cancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
                ToolbarItem(placement: .topBarLeading) {
                    if template.items.count > 1 {
                        Button {
                            showingReorder = true
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .accessibilityLabel("Reorder exercises")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { hideKeyboard() }
                }
            }
            .sheet(isPresented: $showingReorder) {
                ReorderExercisesSheet(template: template)
            }
            .sheet(item: $padTarget) { target in
                // Fresh state per target; see ActiveWorkoutView for why.
                NumberPadSheet(target: target)
                    .id(target.id)
            }
            .sheet(isPresented: $showingPicker) {
                ExercisePickerView(
                    excluding: Set(template.items.map(\.exerciseName))
                ) { exercises in
                    addExercises(exercises)
                }
            }
            .sheet(item: $customRangeFor) { item in
                CustomRepRangeSheet(item: item)
            }
            .sheet(item: $pickingAlternateFor) { item in
                // Multi-select picker reused; the first pick becomes the
                // alternative for this exercise.
                ExercisePickerView(
                    excluding: Set(
                        template.items.map(\.exerciseName)
                            + template.items.compactMap(\.alternate?.exerciseName)
                    )
                ) { exercises in
                    linkAlternate(exercises.first, to: item)
                }
            }
            .onAppear {
                // Items created before per-set planning get plan rows built
                // from their legacy targets, once.
                for item in template.items {
                    item.materializedPlan(in: context)
                }
            }
        }
    }

    // MARK: - Exercise section

    /// One exercise: its planned sets laid out like the live workout rows,
    /// an Add Set button, and the rest picker.
    @ViewBuilder
    private func exerciseSection(_ item: TemplateItem) -> some View {
        Section {
            // Column titles, with the exercise's rest picker beside REPS.
            HStack(spacing: 10) {
                Text("Set")
                    .frame(width: 24)
                Text(settings.weightUnit.label.uppercased())
                    .frame(maxWidth: .infinity)
                Text("")
                    .font(.caption)
                repRangeMenu(for: item)
                    .frame(maxWidth: .infinity)

                Menu {
                    ForEach(Array(stride(from: 15, through: 300, by: 15)), id: \.self) { seconds in
                        Button(WorkoutSession.formatMinutesSeconds(Double(seconds))) {
                            item.restSeconds = seconds
                        }
                    }
                } label: {
                    // Tinted pill so it reads as tappable, unlike the titles.
                    HStack(spacing: 3) {
                        Image(systemName: "timer")
                        Text(WorkoutSession.formatMinutesSeconds(Double(item.restSeconds)))
                            .monospacedDigit()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15), in: .capsule)
                }
                .accessibilityLabel("Rest between sets, \(item.restSeconds) seconds")
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            // Titles only: same font, much less height than a full row.
            .listRowInsets(.vertical, 2)

            ForEach(item.orderedSets) { planSet in
                planSetRow(planSet, item: item)
                    // Taller value boxes, same 44pt row: trade row padding for box.
                    .listRowInsets(.vertical, 3)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            deleteSet(planSet, from: item)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
            }

            Button {
                addSet(to: item)
            } label: {
                Label("Add Set", systemImage: "plus")
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
        } header: {
            HStack {
                Text(item.exerciseName)
                Spacer()
                repCountingMenu(for: item)
                // Sections can't drag-reorder, so ordering lives here instead.
                Menu {
                    Button {
                        move(item, by: -1)
                    } label: {
                        Label("Move Up", systemImage: "arrow.up")
                    }
                    .disabled(item.order == 0)

                    Button {
                        move(item, by: 1)
                    } label: {
                        Label("Move Down", systemImage: "arrow.down")
                    }
                    .disabled(item.order == template.items.count - 1)

                    Divider()

                    if let alternate = item.alternate {
                        Button {
                            makeAlternatePrimary(of: item)
                        } label: {
                            Label(
                                "Switch to \(alternate.exerciseName)",
                                systemImage: "arrow.left.arrow.right"
                            )
                        }
                        Button(role: .destructive) {
                            item.alternate = nil
                        } label: {
                            Label("Unlink Alternative", systemImage: "link.badge.plus")
                        }
                    } else {
                        Button {
                            pickingAlternateFor = item
                        } label: {
                            Label("Add Alternative", systemImage: "arrow.triangle.branch")
                        }
                    }

                    Divider()

                    // Coach: how much the weight goes up at the top of the range.
                    Menu {
                        Picker("Weight Step", selection: Binding(
                            get: { weightStepKg(for: item) },
                            set: { setWeightStep($0, for: item) }
                        )) {
                            ForEach(settings.weightStepChoicesKg, id: \.self) { kg in
                                Text(settings.formattedWeight(fromKilograms: kg)).tag(kg)
                            }
                        }
                    } label: {
                        Label(
                            "Weight Step: \(settings.formattedWeight(fromKilograms: weightStepKg(for: item)))",
                            systemImage: "scalemass"
                        )
                    }

                    Divider()

                    Button(role: .destructive) {
                        deleteItem(item)
                    } label: {
                        Label("Remove Exercise", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.body)
                }
                .accessibilityLabel("Options for \(item.exerciseName)")
            }
        } footer: {
            // Kept: the only always-visible sign that a pairing exists.
            if let alternate = item.alternate {
                Label("Alternative: \(alternate.exerciseName)", systemImage: "arrow.triangle.branch")
                    .font(.caption2)
            }
        }
    }

    // MARK: - Rep counting

    private func libraryExercise(named name: String) -> Exercise? {
        exercises.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    private func countingMode(for item: TemplateItem) -> RepCountingMode {
        libraryExercise(named: item.exerciseName)?.repCountingMode ?? .off
    }

    /// The library exercise for an item, added as a custom one if missing,
    /// so per-exercise settings apply in every workout.
    private func libraryExerciseCreating(for item: TemplateItem) -> Exercise {
        if let exercise = libraryExercise(named: item.exerciseName) {
            return exercise
        }
        let exercise = Exercise(name: item.exerciseName, muscleGroup: item.muscleGroup, isCustom: true)
        context.insert(exercise)
        return exercise
    }

    private func setCountingMode(_ mode: RepCountingMode, for item: TemplateItem) {
        libraryExerciseCreating(for: item).repCountingMode = mode
    }

    // MARK: - Coach

    private func weightStepKg(for item: TemplateItem) -> Double {
        CoachSupport.weightStepKg(for: item.exerciseName, in: exercises, settings: settings)
    }

    private func setWeightStep(_ kg: Double, for item: TemplateItem) {
        libraryExerciseCreating(for: item).weightStepKg = kg
    }

    /// The REPS column title doubles as the coach rep-range picker.
    private func repRangeMenu(for item: TemplateItem) -> some View {
        let range = item.repRange
        return Menu {
            Section("Coach rep range") {
                ForEach(RepRange.presets, id: \.0) { low, high in
                    Button {
                        item.repRange = RepRange(low: low, high: high)
                    } label: {
                        if range?.low == low && range?.high == high {
                            Label("\(low)–\(high)", systemImage: "checkmark")
                        } else {
                            Text("\(low)–\(high)")
                        }
                    }
                }
                Button("Custom…") { customRangeFor = item }
            }
            if range != nil {
                Button("Off", role: .destructive) { item.repRange = nil }
            }
        } label: {
            HStack(spacing: 3) {
                Text(range.map { "REPS \($0.label)" } ?? "REPS")
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(range == nil ? Color.secondary : Color.accentColor)
            .padding(.horizontal, range == nil ? 0 : 8)
            .padding(.vertical, 4)
            .background(
                range == nil ? Color.clear : Color.accentColor.opacity(0.15),
                in: .capsule
            )
        }
        .accessibilityLabel(range.map { "Rep range \($0.label), change" } ?? "Set a coach rep range")
    }

    /// Header pill: how this exercise's reps get counted.
    private func repCountingMenu(for item: TemplateItem) -> some View {
        let mode = countingMode(for: item)
        return Menu {
            Picker(
                "Count reps with",
                selection: Binding(
                    get: { countingMode(for: item) },
                    set: { setCountingMode($0, for: item) }
                )
            ) {
                ForEach(RepCountingMode.allCases) { option in
                    Label(option.label, systemImage: option.systemImage)
                        .tag(option)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: mode.systemImage)
                Text(mode.shortLabel)
            }
            .font(.caption.weight(.semibold))
            .textCase(nil)
            .foregroundStyle(mode == .off ? Color.secondary : Color.accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                (mode == .off ? Color.gray : Color.accentColor).opacity(0.15),
                in: .capsule
            )
        }
        .accessibilityLabel("Rep counting for \(item.exerciseName): \(mode.label)")
    }

    /// Swaps which variant lives in the template (and is therefore editable
    /// and the default when starting a workout). Plans travel with their
    /// exercise, so nothing is lost in the swap.
    private func makeAlternatePrimary(of item: TemplateItem) {
        guard let alternate = item.alternate else { return }
        alternate.order = item.order
        alternate.restSeconds = item.restSeconds
        item.alternate = nil
        alternate.template = item.template
        item.template = nil
        alternate.alternate = item
    }

    private func move(_ item: TemplateItem, by offset: Int) {
        var ordered = template.orderedItems
        guard let index = ordered.firstIndex(where: { $0 === item }) else { return }
        let target = index + offset
        guard ordered.indices.contains(target) else { return }
        ordered.swapAt(index, target)
        for (newIndex, moved) in ordered.enumerated() {
            moved.order = newIndex
        }
    }

    private func planSetRow(_ planSet: TemplateSet, item: TemplateItem) -> some View {
        HStack(spacing: 10) {
            Text("\(planSet.setNumber)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(.gray.opacity(0.15)))

            planValueBox(
                settings.displayWeight(fromKilograms: planSet.weightKg)
                    .formatted(.number.precision(.fractionLength(0...1))),
                isPlaceholder: planSet.weightKg <= 0
            ) {
                padTarget = makePadTarget(for: planSet, in: item, field: .weight)
            }

            Text("x")
                .font(.caption)
                .foregroundStyle(.tertiary)

            planValueBox("\(planSet.reps)", isPlaceholder: planSet.reps <= 0) {
                padTarget = makePadTarget(for: planSet, in: item, field: .reps)
            }
        }
    }

    private func planValueBox(
        _ text: String,
        isPlaceholder: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(isPlaceholder ? "--" : text)
                .font(.callout)
                .foregroundStyle(isPlaceholder ? .tertiary : .primary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 38)
                .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Number pad chaining

    private enum PadField { case weight, reps }

    /// One editable cell, wired so Next walks weight -> reps -> next set,
    /// crossing into the next exercise at the end, and Copy Down fills the
    /// rest of this exercise's sets.
    private func makePadTarget(
        for planSet: TemplateSet,
        in item: TemplateItem,
        field: PadField
    ) -> NumberPadTarget {
        NumberPadTarget(
            title: "\(item.exerciseName) · Set \(planSet.setNumber)",
            unit: field == .weight ? settings.weightUnit.label : "reps",
            allowsDecimal: field == .weight,
            initialValue: field == .weight
                ? settings.displayWeight(fromKilograms: planSet.weightKg)
                : Double(planSet.reps),
            step: field == .weight ? 0.5 : 1,
            onCommit: { value in
                apply(value, to: planSet, field: field)
            },
            onCopyDown: { value in
                apply(value, to: planSet, field: field)
                for follower in item.orderedSets
                where follower.setNumber > planSet.setNumber {
                    apply(value, to: follower, field: field)
                }
            },
            next: {
                nextPadTarget(after: planSet, in: item, field: field)
            }
        )
    }

    private func apply(_ value: Double, to planSet: TemplateSet, field: PadField) {
        switch field {
        case .weight:
            planSet.weightKg = settings.kilograms(fromDisplayWeight: value)
        case .reps:
            planSet.reps = max(0, Int(value))
        }
    }

    private func nextPadTarget(
        after planSet: TemplateSet,
        in item: TemplateItem,
        field: PadField
    ) -> NumberPadTarget? {
        // Weight hands off to reps of the same set.
        if field == .weight {
            return makePadTarget(for: planSet, in: item, field: .reps)
        }
        // Reps hands off to the next set's weight...
        let sets = item.orderedSets
        if let index = sets.firstIndex(where: { $0 === planSet }), index + 1 < sets.count {
            return makePadTarget(for: sets[index + 1], in: item, field: .weight)
        }
        // ...or the first set of the next exercise.
        let items = template.orderedItems
        if let itemIndex = items.firstIndex(where: { $0 === item }) {
            for nextItem in items.dropFirst(itemIndex + 1) {
                if let first = nextItem.orderedSets.first {
                    return makePadTarget(for: first, in: nextItem, field: .weight)
                }
            }
        }
        return nil
    }

    // MARK: - Actions

    private func addSet(to item: TemplateItem) {
        let last = item.orderedSets.last
        let planSet = TemplateSet(
            setNumber: (item.sets.map(\.setNumber).max() ?? 0) + 1,
            reps: last?.reps ?? 8,
            weightKg: last?.weightKg ?? 0
        )
        planSet.item = item
        context.insert(planSet)
    }

    private func deleteSet(_ planSet: TemplateSet, from item: TemplateItem) {
        context.delete(planSet)
        for (index, remaining) in item.orderedSets.filter({ $0 !== planSet }).enumerated() {
            remaining.setNumber = index + 1
        }
    }

    private func deleteItem(_ item: TemplateItem) {
        context.delete(item)
        renumber()
    }

    /// Creates the alternative as a full TemplateItem mirroring the primary's
    /// set structure (same set count and reps, weight starts empty -- it's a
    /// different movement, the load won't transfer).
    private func linkAlternate(_ exercise: Exercise?, to item: TemplateItem) {
        guard let exercise else { return }

        let alternate = TemplateItem(
            exerciseName: exercise.name,
            muscleGroup: exercise.muscleGroup,
            restSeconds: item.restSeconds
        )
        alternate.repRange = item.repRange
        context.insert(alternate)

        for planSet in item.orderedSets {
            let mirrored = TemplateSet(
                setNumber: planSet.setNumber,
                reps: planSet.reps,
                weightKg: 0
            )
            mirrored.item = alternate
            context.insert(mirrored)
        }

        item.alternate = alternate
    }

    private func addExercises(_ exercises: [Exercise]) {
        var nextOrder = (template.items.map(\.order).max() ?? -1) + 1
        for exercise in exercises {
            let item = TemplateItem(
                exerciseName: exercise.name,
                muscleGroup: exercise.muscleGroup,
                order: nextOrder
            )
            item.template = template
            context.insert(item)
            item.materializedPlan(in: context)
            nextOrder += 1
        }
    }

    private func renumber() {
        for (index, item) in template.orderedItems.enumerated() {
            item.order = index
        }
    }

    private func save() {
        template.name = template.name.trimmingCharacters(in: .whitespacesAndNewlines)
        for item in template.items {
            item.refreshLegacySummary()
        }
        renumber()
        try? context.save()
        // Keep the watch's copy of the library current.
        PhoneSyncService.shared.pushTemplates(settings: settings)
        dismiss()
    }

    private func cancel() {
        if isNew {
            context.delete(template)
        }
        // Roll back any edits made to an existing template.
        context.rollback()
        dismiss()
    }

    private func hideKeyboard() {
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
    }
}

/// Drag-to-reorder every exercise at once. Text-only rows, so a permanently
/// active edit mode is safe here (unlike the main editor form, where it
/// fought the text fields).
private struct ReorderExercisesSheet: View {
    @Environment(\.dismiss) private var dismiss

    let template: WorkoutTemplate

    var body: some View {
        NavigationStack {
            List {
                ForEach(template.orderedItems) { item in
                    HStack {
                        Text(item.exerciseName)
                        Spacer()
                        Text(item.muscleGroup.label)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .onMove { source, destination in
                    var ordered = template.orderedItems
                    ordered.move(fromOffsets: source, toOffset: destination)
                    for (index, item) in ordered.enumerated() {
                        item.order = index
                    }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Reorder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}



/// Pick any rep range for the coach.
private struct CustomRepRangeSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: TemplateItem

    @State private var low = 8
    @State private var high = 12

    var body: some View {
        NavigationStack {
            Form {
                Stepper("From \(low) reps", value: $low, in: 1...50)
                Stepper("To \(high) reps", value: $high, in: 1...50)
            }
            .navigationTitle("Rep Range")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        item.repRange = RepRange(low: min(low, high), high: max(low, high))
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let range = item.repRange {
                    low = range.low
                    high = range.high
                }
            }
        }
        .presentationDetents([.height(220)])
    }
}
