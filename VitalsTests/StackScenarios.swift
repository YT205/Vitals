import Foundation

/// Named stack scenarios with the rep count a person would report.
enum StackScenarios {
    typealias Rep = StackMotionSimulator.Rep

    static var all: [(name: String, expected: Int, samples: [(t: Double, a: Double)])] { all(seed: 42) }

    /// The same scenarios with a different noise pattern per seed.
    static func all(seed: UInt64) -> [(name: String, expected: Int, samples: [(t: Double, a: Double)])] {
        var list: [(String, Int, [(t: Double, a: Double)])] = []
        var sim = StackMotionSimulator()
        sim.seed = seed

        list.append(("long travel x10", 10,
                     sim.samples(Array(repeating: Rep(travel: 0.30), count: 10))))
        list.append(("short travel 6cm x12", 12,
                     sim.samples(Array(repeating: Rep(travel: 0.06, up: 0.6, topHold: 0.2, down: 0.8, bottomHold: 0.4), count: 12))))
        list.append(("long top pauses x8", 8,
                     sim.samples(Array(repeating: Rep(travel: 0.25, topHold: 2.0), count: 8))))
        list.append(("fast, no holds x15", 15,
                     sim.samples(Array(repeating: Rep(travel: 0.20, up: 0.5, topHold: 0, down: 0.5, bottomHold: 0), count: 15))))
        list.append(("slow tempo x6", 6,
                     sim.samples(Array(repeating: Rep(travel: 0.35, up: 2.0, topHold: 1.0, down: 3.0, bottomHold: 1.0), count: 6))))

        // Fatigue: travel shrinks, then a partial rep (~27% of typical) that
        // a lifter would not count.
        var fatigue = (0..<10).map { Rep(travel: 0.30 - Double($0) * 0.012, up: 1.0 + Double($0) * 0.08) }
        fatigue.append(Rep(travel: 0.07, up: 1.5, topHold: 0.5, down: 0.8))
        list.append(("fatigue + partial x10", 10, sim.samples(fatigue)))

        var jolty = StackMotionSimulator()
        jolty.seed = seed
        jolty.jolts = [0.5, 1.2, 1.5]
        jolty.leadIn = 3
        list.append(("setup jolts then x10", 10,
                     jolty.samples(Array(repeating: Rep(travel: 0.28), count: 10))))

        var thud = StackMotionSimulator()
        thud.seed = seed
        thud.landingThud = true
        list.append(("landing thud x10", 10,
                     thud.samples(Array(repeating: Rep(travel: 0.28), count: 10))))

        var idle = StackMotionSimulator()
        idle.seed = seed
        idle.leadIn = 20
        idle.jolts = [3, 7, 7.5, 12, 15]
        list.append(("idle with jolts", 0, idle.samples([])))

        var noisy = StackMotionSimulator()
        noisy.noise = 0.35
        noisy.bias = 0.12
        noisy.seed = seed &+ 7
        list.append(("noisy sensor x10", 10,
                     noisy.samples(Array(repeating: Rep(travel: 0.25), count: 10))))
        return list
    }
}
