import Foundation

/// A target rep range for an exercise, e.g. 8–12.
struct RepRange: Codable, Hashable, Sendable {
    let low: Int
    let high: Int

    init?(low: Int?, high: Int?) {
        guard let low, let high, low > 0, high >= low else { return nil }
        self.low = low
        self.high = high
    }

    var label: String { low == high ? "\(low)" : "\(low)–\(high)" }

    /// Presets offered in the editor.
    static let presets: [(Int, Int)] = [(3, 5), (5, 8), (6, 10), (8, 12), (10, 15), (12, 15), (15, 20)]
}

/// Double progression with one twist (the user's rule): if any working set
/// reached the top of the range last time, every set goes up one weight step
/// and the rep target drops to the bottom of the range. Otherwise each set
/// aims for one more rep than last time, within the range.
///
/// "Last time" is the plan's numbers -- the plan is rewritten with what was
/// actually lifted after every workout. Pure and shared with the watch.
enum ProgressionCoach {
    struct LastSet: Hashable {
        let setNumber: Int
        let weightKg: Double
        let reps: Int
    }

    struct SetTarget: Hashable {
        let setNumber: Int
        let lastWeightKg: Double
        let lastReps: Int
        let weightKg: Double
        let reps: Int
    }

    struct Advice: Hashable {
        let range: RepRange
        /// Top of the range was reached last time: today is a heavier day.
        let bump: Bool
        let targets: [SetTarget]

        func target(forSet setNumber: Int) -> SetTarget? {
            targets.first { $0.setNumber == setNumber }
        }
    }

    /// - Parameters:
    ///   - last: last time's working sets (warmups excluded).
    ///   - stepKg: the exercise's weight step.
    ///   - roundKg: rounds a weight for display (e.g. to 0.1 lb), so targets
    ///     read 55 rather than 54.98.
    static func advise(
        last: [LastSet],
        range: RepRange,
        stepKg: Double,
        roundKg: (Double) -> Double = { $0 }
    ) -> Advice {
        let sets = last.sorted { $0.setNumber < $1.setNumber }
        // Only a set with a real weight can earn a bump.
        let bump = stepKg > 0 && sets.contains { $0.reps >= range.high && $0.weightKg > 0 }

        let targets = sets.map { set in
            if bump {
                let heavier = set.weightKg > 0 ? roundKg(set.weightKg + stepKg) : set.weightKg
                return SetTarget(
                    setNumber: set.setNumber,
                    lastWeightKg: set.weightKg,
                    lastReps: set.reps,
                    weightKg: heavier,
                    reps: range.low
                )
            }
            let reps = set.reps <= 0 ? range.low : min(max(set.reps + 1, range.low), range.high)
            return SetTarget(
                setNumber: set.setNumber,
                lastWeightKg: set.weightKg,
                lastReps: set.reps,
                weightKg: set.weightKg,
                reps: reps
            )
        }
        return Advice(range: range, bump: bump, targets: targets)
    }

    enum Outcome: Equatable {
        /// Reached the top of the range: weight goes up next workout.
        case topOfRange
        /// More reps than last time at the same or more weight, or more
        /// weight with reps in the range.
        case beatLast
        /// Matched the goal exactly or did the same as last time.
        case matched
        /// Fewer reps than last time / the goal.
        case short
    }

    /// How a performed set compares, for the done feedback.
    static func outcome(reps: Int, weightKg: Double, target: SetTarget, range: RepRange) -> Outcome {
        let heavier = weightKg > target.lastWeightKg + 0.01
        let sameWeight = abs(weightKg - target.lastWeightKg) <= 0.01
        if reps >= range.high, weightKg > 0, heavier || sameWeight {
            return .topOfRange
        }
        if (sameWeight && reps > target.lastReps) || (heavier && reps >= range.low) {
            return .beatLast
        }
        if reps >= target.reps || (sameWeight && reps == target.lastReps) {
            return .matched
        }
        return .short
    }
}
