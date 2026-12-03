import Foundation
import SwiftData

/// Phone-side glue between the plan models and `ProgressionCoach`.
enum CoachSupport {
    /// The exercise's weight step, or the default for the user's units.
    static func weightStepKg(for exerciseName: String, in exercises: [Exercise], settings: AppSettings) -> Double {
        exercises
            .first { $0.name.caseInsensitiveCompare(exerciseName) == .orderedSame }?
            .weightStepKg ?? settings.defaultWeightStepKg
    }

    static func weightStepKg(for exerciseName: String, context: ModelContext, settings: AppSettings) -> Double {
        let exercises = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
        return weightStepKg(for: exerciseName, in: exercises, settings: settings)
    }

    /// Today's advice for a plan item, from its plan (= last time's numbers).
    static func advice(for item: TemplateItem, stepKg: Double, settings: AppSettings) -> ProgressionCoach.Advice? {
        guard let range = item.repRange else { return nil }
        let last = item.displayPlan.map {
            ProgressionCoach.LastSet(setNumber: $0.setNumber, weightKg: $0.weightKg, reps: $0.reps)
        }
        return ProgressionCoach.advise(
            last: last,
            range: range,
            stepKg: stepKg,
            roundKg: { settings.roundedForDisplay(kilograms: $0) }
        )
    }
}
