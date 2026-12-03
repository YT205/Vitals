import Testing
import simd
@testable import Vitals

/// Replays synthetic stack motion through the counter. Real recordings from
/// the Rep Counting Lab get added here once collected.
struct StackRepCounterTests {
    private func count(_ samples: [(t: Double, a: Double)]) -> Int {
        var counter = StackRepCounter()
        for sample in samples {
            counter.process(t: sample.t, verticalAcceleration: sample.a)
        }
        return counter.count
    }

    @Test("Scenarios count exactly (reference noise pattern)")
    func referenceScenarios() {
        // The trailing half rep has its own test with an allowance.
        for scenario in StackScenarios.all where !scenario.name.hasPrefix("fatigue") {
            #expect(count(scenario.samples) == scenario.expected, "\(scenario.name)")
        }
    }

    @Test("Robust across noise patterns", arguments: Array(UInt64(1)...20))
    func acrossSeeds(seed: UInt64) {
        for scenario in StackScenarios.all(seed: seed)
        where !scenario.name.hasPrefix("fatigue") {
            #expect(count(scenario.samples) == scenario.expected, "\(scenario.name), seed \(seed)")
        }
    }

    @Test("A trailing half rep is usually ignored")
    func partialRepMostlyIgnored() {
        let wrong = (UInt64(1)...20).filter { seed in
            let scenario = StackScenarios.all(seed: seed).first { $0.name.hasPrefix("fatigue") }!
            return count(scenario.samples) != scenario.expected
        }
        // Known limitation: occasionally counted. Corrected on the watch/phone.
        #expect(wrong.count <= 3)
    }

    @Test("Counts as the plate lands, not seconds later", arguments: [false, true])
    func countTiming(landingThud: Bool) {
        let reps = Array(repeating: StackMotionSimulator.Rep(travel: 0.28), count: 8)
        for seed in UInt64(1)...10 {
            var sim = StackMotionSimulator()
            sim.seed = seed
            sim.landingThud = landingThud
            var landings: [Double] = []
            var t = sim.leadIn
            for rep in reps {
                t += rep.up + rep.topHold + rep.down
                landings.append(t)
                t += rep.bottomHold
            }
            var counter = StackRepCounter()
            var countTimes: [Double] = []
            for sample in sim.samples(reps) where counter.process(t: sample.t, verticalAcceleration: sample.a) {
                countTimes.append(sample.t)
            }
            #expect(countTimes.count == reps.count, "seed \(seed)")
            for (counted, landed) in zip(countTimes, landings) {
                // Within the last stretch of the lowering, never after landing.
                #expect(counted - landed <= 0.3, "seed \(seed): \(counted - landed)s after landing")
                #expect(counted - landed >= -1.0, "seed \(seed): counted too early")
            }
        }
    }

    @Test("Device-frame input: phone flat or tilted on the plate")
    func deviceFrameProjection() {
        let samples = StackMotionSimulator().samples(
            Array(repeating: .init(travel: 0.25), count: 8)
        )
        for gravity in [SIMD3<Double>(0, 0, -1), SIMD3<Double>(0.3, -0.2, -0.93)] {
            let g = gravity / simd_length(gravity)
            var counter = StackRepCounter()
            for sample in samples {
                // Vertical (up) acceleration in g, expressed in device axes.
                let ua = -g * (sample.a / 9.80665)
                counter.process(t: sample.t, userAcceleration: ua, gravity: g)
            }
            #expect(counter.count == 8)
        }
    }
}
