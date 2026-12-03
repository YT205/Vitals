#if DEBUG
import SwiftData
import SwiftUI

/// Debug-only: launch with `-vitalsScreenshot editor|workout` to open a
/// screen with sample data in an in-memory store, for checking layout in the
/// simulator (`xcrun simctl launch … -vitalsScreenshot workout`). Never
/// compiled into release builds; never touches the real store.
enum ScreenshotHarness {
    static var mode: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-vitalsScreenshot"), index + 1 < args.count else {
            return nil
        }
        return args[index + 1]
    }
}

struct ScreenshotHarnessView: View {
    let mode: String

    @State private var sample = ScreenshotSample.make()

    var body: some View {
        Group {
            switch mode {
            case "editor":
                TemplateEditorView(template: sample.template, isNew: false)
            default:
                NavigationStack {
                    ActiveWorkoutView(session: sample.session, template: sample.template)
                }
            }
        }
        .modelContainer(sample.container)
    }
}

@MainActor
private struct ScreenshotSample {
    let container: ModelContainer
    let template: WorkoutTemplate
    let session: WorkoutSession

    static func make() -> ScreenshotSample {
        let container = VitalsModelContainer.preview
        let context = container.mainContext
        let lb = 0.453_592_37

        let template = WorkoutTemplate(name: "Push Day")
        context.insert(template)

        // (name, group, range, sets as (lb, reps))
        let plan: [(String, MuscleGroup, (Int, Int), [(Double, Int)])] = [
            ("Incline Dumbbell Press", .chest, (8, 12), [(50, 10), (50, 9), (50, 8)]),
            ("Lat Pulldown", .back, (8, 12), [(120, 12), (120, 11), (120, 10)]),
        ]
        let session = WorkoutSession(title: template.name)
        context.insert(session)

        for (order, exercise) in plan.enumerated() {
            let item = TemplateItem(exerciseName: exercise.0, muscleGroup: exercise.1, order: order)
            item.repRange = RepRange(low: exercise.2.0, high: exercise.2.1)
            item.template = template
            context.insert(item)
            for (index, set) in exercise.3.enumerated() {
                let planSet = TemplateSet(setNumber: index + 1, reps: set.1, weightKg: set.0 * lb)
                planSet.item = item
                context.insert(planSet)

                let entry = SetEntry(
                    exerciseName: exercise.0,
                    muscleGroup: exercise.1,
                    exerciseOrder: order,
                    setNumber: index + 1,
                    weightKg: set.0 * lb,
                    reps: set.1
                )
                entry.session = session
                context.insert(entry)
            }
        }
        return ScreenshotSample(container: container, template: template, session: session)
    }
}
#endif
