import Foundation

/// Synthesizes the vertical acceleration of a weight stack's top plate, with
/// sensor noise, bias and jolts, so the stack counter can be tested without a
/// gym. Real recordings (Documents/MotionRecordings) will join these.
struct StackMotionSimulator {
    struct Rep {
        var travel: Double          // m
        var up: Double = 1.0        // s
        var topHold: Double = 0.3   // s
        var down: Double = 1.5      // s
        var bottomHold: Double = 0.6
    }

    var rateHz = 50.0
    var noise = 0.15        // m/s² (≈0.015 g) white noise
    var bias = 0.05         // m/s² constant sensor bias
    var seed: UInt64 = 42

    /// Seconds of stillness before the first rep and after the last.
    var leadIn = 2.0
    var leadOut = 2.0
    /// Jolts (phone placed, pin set): times in seconds. A resting phone that
    /// gets bumped ends up still again, so each is a ±3 m/s² pair (40 ms).
    var jolts: [Double] = []
    /// The plate landing on the stack at the bottom of every rep: a ringing
    /// jolt (~10 Hz, decaying over ~0.4 s) plus a brief sensor offset.
    var landingThud = false

    func samples(_ reps: [Rep]) -> [(t: Double, a: Double)] {
        // Segments of the clean acceleration profile.
        var segments: [(duration: Double, accel: (Double) -> Double)] = [(leadIn, { _ in 0 })]
        for rep in reps {
            segments.append((rep.up, Self.cosineMove(distance: rep.travel, duration: rep.up)))
            segments.append((rep.topHold, { _ in 0 }))
            segments.append((rep.down, Self.cosineMove(distance: -rep.travel, duration: rep.down)))
            segments.append((rep.bottomHold, { _ in 0 }))
        }
        segments.append((leadOut, { _ in 0 }))

        var rng = SplitMix64(seed: seed)
        // When each rep's lowering ends (the plate lands).
        var landings: [Double] = []
        var cursor = leadIn
        for rep in reps {
            cursor += rep.up + rep.topHold + rep.down
            landings.append(cursor)
            cursor += rep.bottomHold
        }

        var output: [(Double, Double)] = []
        let dt = 1 / rateHz
        var t = 0.0
        var segmentStart = 0.0
        for segment in segments {
            while t < segmentStart + segment.duration {
                var a = segment.accel(t - segmentStart) + bias + noise * rng.gaussian()
                if landingThud, let land = landings.last(where: { $0 <= t }), t - land < 2 {
                    let s = t - land
                    a += 4 * exp(-s / 0.12) * sin(2 * .pi * 10 * s)   // ringing
                    a += 0.08 * exp(-s / 0.8)                           // settling offset
                }
                if jolts.contains(where: { t >= $0 && t < $0 + 0.02 }) { a += 3 }
                if jolts.contains(where: { t >= $0 + 0.02 && t < $0 + 0.04 }) { a -= 3 }
                output.append((t, a))
                t += dt
            }
            segmentStart += segment.duration
        }
        return output
    }

    /// p(s) = D/2 (1 - cos(pi s / T))  ->  a(s) = D/2 (pi/T)^2 cos(pi s / T)
    private static func cosineMove(distance: Double, duration: Double) -> (Double) -> Double {
        { s in distance / 2 * pow(Double.pi / duration, 2) * cos(Double.pi * s / duration) }
    }
}

struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func uniform() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func gaussian() -> Double {
        let u1 = max(uniform(), 1e-12), u2 = uniform()
        return sqrt(-2 * log(u1)) * cos(2 * .pi * u2)
    }
}
