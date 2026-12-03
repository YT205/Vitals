import Testing
@testable import Vitals

struct ProgressionCoachTests {
    private let range = RepRange(low: 8, high: 12)!
    private let fiveLb = 2.267_96

    private func last(_ sets: [(Double, Int)]) -> [ProgressionCoach.LastSet] {
        sets.enumerated().map { .init(setNumber: $0.offset + 1, weightKg: $0.element.0, reps: $0.element.1) }
    }

    @Test("Below the top: one more rep per set, same weight")
    func oneMoreRep() {
        let advice = ProgressionCoach.advise(last: last([(50, 10), (50, 9), (50, 8)]), range: range, stepKg: fiveLb)
        #expect(!advice.bump)
        #expect(advice.targets.map(\.reps) == [11, 10, 9])
        #expect(advice.targets.map(\.weightKg) == [50, 50, 50])
    }

    @Test("Any one set at the top: every set goes up, reps reset to the bottom")
    func anySetBumpsAll() {
        let advice = ProgressionCoach.advise(last: last([(50, 12), (50, 10), (45, 9)]), range: range, stepKg: fiveLb)
        #expect(advice.bump)
        #expect(advice.targets.map(\.reps) == [8, 8, 8])
        #expect(advice.targets.map(\.weightKg) == [50 + fiveLb, 50 + fiveLb, 45 + fiveLb])
    }

    @Test("Reps are clamped into the range")
    func clamped() {
        let advice = ProgressionCoach.advise(last: last([(50, 5), (50, 11)]), range: range, stepKg: fiveLb)
        #expect(advice.targets.map(\.reps) == [8, 12])
    }

    @Test("First time (no reps logged): aim for the bottom of the range")
    func firstTime() {
        let advice = ProgressionCoach.advise(last: last([(0, 0), (0, 0)]), range: range, stepKg: fiveLb)
        #expect(!advice.bump)
        #expect(advice.targets.map(\.reps) == [8, 8])
    }

    @Test("No weight logged: never suggests a bump")
    func noWeightNoBump() {
        let advice = ProgressionCoach.advise(last: last([(0, 12)]), range: range, stepKg: fiveLb)
        #expect(!advice.bump)
        #expect(advice.targets.first?.reps == 12)
    }

    @Test("Bumped weight is rounded for display")
    func rounding() {
        let roundToTenthLb: (Double) -> Double = { kg in
            let lb = (kg / 0.453_592_37 * 10).rounded() / 10
            return lb * 0.453_592_37
        }
        let fiftyLb = 50 * 0.453_592_37
        let advice = ProgressionCoach.advise(last: last([(fiftyLb, 12)]), range: range, stepKg: fiveLb, roundKg: roundToTenthLb)
        let lb = advice.targets[0].weightKg / 0.453_592_37
        #expect(abs(lb - 55) < 0.001)
    }

    @Test("Outcomes for the done feedback")
    func outcomes() {
        let target = ProgressionCoach.SetTarget(setNumber: 1, lastWeightKg: 50, lastReps: 9, weightKg: 50, reps: 10)
        #expect(ProgressionCoach.outcome(reps: 12, weightKg: 50, target: target, range: range) == .topOfRange)
        #expect(ProgressionCoach.outcome(reps: 10, weightKg: 50, target: target, range: range) == .beatLast)
        #expect(ProgressionCoach.outcome(reps: 9, weightKg: 50, target: target, range: range) == .matched)
        #expect(ProgressionCoach.outcome(reps: 7, weightKg: 50, target: target, range: range) == .short)
        // Went up in weight and stayed in range: progress.
        #expect(ProgressionCoach.outcome(reps: 8, weightKg: 52.5, target: target, range: range) == .beatLast)
        // Went down in weight: hitting the top doesn't earn a bump message.
        #expect(ProgressionCoach.outcome(reps: 12, weightKg: 45, target: target, range: range) != .topOfRange)
    }

    @Test("Invalid ranges are rejected")
    func invalidRange() {
        #expect(RepRange(low: 12, high: 8) == nil)
        #expect(RepRange(low: nil, high: 8) == nil)
        #expect(RepRange(low: 0, high: 8) == nil)
    }
}
