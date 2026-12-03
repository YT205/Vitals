import Foundation
import simd

/// Counts reps from an iPhone lying on a weight stack's top plate.
///
/// The top plate rises on every concentric and falls on every eccentric,
/// whatever pin is selected, so a rep is "a real rise, then a fall back".
/// How far the stack travels depends on the machine (range of motion, 2:1
/// cable ratios), so there's no fixed distance: the first rep only has to
/// clear a small floor, and every rep after must reach a fraction of the
/// typical travel seen so far in the set.
///
/// Pipeline per sample: vertical acceleration (device motion projected on
/// gravity) → bias removal + low-pass → leaky integration to velocity →
/// direction phases with a deadband → per-phase displacement → rep logic.
/// Displacement is measured per phase, so integration drift never builds up.
struct StackRepCounter {
    struct Config {
        /// Low-pass on vertical acceleration, Hz. Reps live well under 2 Hz.
        var accelCutoffHz = 3.0
        /// Slow high-pass on acceleration, seconds: removes sensor bias.
        var accelBiasTau = 0.8
        /// Leak on integrated velocity, seconds: keeps drift bounded.
        var velocityTau = 2.0
        /// |velocity| below this (m/s) counts as "not moving".
        var velocityDeadband = 0.035
        /// Time spent still before the current phase is closed, seconds.
        var stillTimeout = 0.5
        /// The first rep (nothing learned yet) must travel at least this, m.
        var firstRepMinTravel = 0.04
        /// Later reps must travel this fraction of the typical rep...
        var relativeThreshold = 0.5
        /// ...and never less than this, m.
        var minTravel = 0.025
        /// The return must cover this fraction of the rise to count.
        var returnFraction = 0.4
        /// Reps are counted live, as the plate lands -- not after the stack
        /// settles (wobble at the bottom can keep the "still moving" phase
        /// open for seconds). Primary trigger: the lowering has slowed below
        /// this fraction of its peak speed and returned at least
        /// `returnFraction` of the rise.
        var landingSpeedFraction = 0.25
        /// Backup trigger: the lowering has covered this multiple of the
        /// rise. (Lower values count the first rep of a set early, because
        /// its rise reads short.) If neither fires, the rep is judged when
        /// the phase closes.
        var liveReturnFraction = 1.5
        /// Phases shorter than this are ignored as jolts, seconds.
        var minPhaseDuration = 0.2
        /// A rise waits at most this long for its return, seconds.
        var maxRepDuration = 10.0
    }

    private enum Direction { case none, up, down }

    let config: Config

    /// Diagnostics for replay tests: every closed phase (rise?, travel m,
    /// duration s, time s).
    var onPhase: ((_ rise: Bool, _ travel: Double, _ duration: Double, _ t: Double) -> Void)?

    private(set) var count = 0
    /// Typical travel of counted reps (m), learned during the set.
    private(set) var typicalTravel: Double?

    private var lastT: Double?
    private var firstT = 0.0
    private var biasEstimate = 0.0
    /// Raw samples from the warm-up window; their median seeds the bias, so
    /// a bump while placing the phone doesn't skew it.
    private var warmupValues: [Double] = []
    private var filteredAccel = 0.0
    private var velocity = 0.0

    private var direction = Direction.none
    private var phaseStart = 0.0
    private var phaseDisplacement = 0.0
    private var phasePeakSpeed = 0.0
    private var stillSince: Double?
    private var zeroedThisStill = false

    /// The rise waiting for its return, and how much has returned so far.
    private var pendingRise: (travel: Double, at: Double)?
    private var returned = 0.0

    private static let warmup = 0.5

    init(config: Config = Config()) {
        self.config = config
    }

    /// Current threshold a rise must clear to become a rep candidate.
    var riseThreshold: Double {
        guard let typicalTravel else { return config.firstRepMinTravel }
        return max(config.minTravel, config.relativeThreshold * typicalTravel)
    }

    /// Feeds one device-motion sample (g units, device frame). Returns true
    /// when `count` went up.
    @discardableResult
    mutating func process(t: Double, userAcceleration: SIMD3<Double>, gravity: SIMD3<Double>) -> Bool {
        let gLength = simd_length(gravity)
        guard gLength > 0.1 else { return false }
        // Gravity points down; the "up" component of user acceleration.
        let up = -simd_dot(userAcceleration, gravity / gLength) * 9.80665
        return process(t: t, verticalAcceleration: up)
    }

    /// Feeds one vertical acceleration sample (m/s², up positive).
    @discardableResult
    mutating func process(t: Double, verticalAcceleration a: Double) -> Bool {
        guard let previous = lastT else {
            lastT = t
            firstT = t
            warmupValues = [a]
            return false
        }
        let dt = min(max(t - previous, 0), 0.1)
        lastT = t
        guard dt > 0 else { return false }

        // Bias: the median of the first half second (the phone is usually
        // still while you get set), then a slow running mean.
        if t - firstT < Self.warmup {
            warmupValues.append(a)
            return false
        }
        if !warmupValues.isEmpty {
            let sorted = warmupValues.sorted()
            biasEstimate = sorted[sorted.count / 2]
            warmupValues = []
        }
        biasEstimate += (a - biasEstimate) * (dt / (config.accelBiasTau + dt))
        let unbiased = a - biasEstimate
        let rc = 1 / (2 * Double.pi * config.accelCutoffHz)
        filteredAccel += (unbiased - filteredAccel) * (dt / (rc + dt))

        // Leaky integration to velocity.
        let leak = config.velocityTau / (config.velocityTau + dt)
        velocity = leak * (velocity + filteredAccel * dt)

        let before = count
        updatePhase(t: t, dt: dt)

        // A rise that never came back is stale (re-rack, walked away).
        if let rise = pendingRise, t - rise.at > config.maxRepDuration {
            pendingRise = nil
            returned = 0
        }
        return count > before
    }

    // MARK: - Phases

    private mutating func updatePhase(t: Double, dt: Double) {
        let moving: Direction
        if velocity > config.velocityDeadband {
            moving = .up
        } else if velocity < -config.velocityDeadband {
            moving = .down
        } else {
            moving = .none
        }

        if moving == .none {
            // Still: keep the phase open briefly (turnarounds pass through
            // the deadband), then close it.
            if stillSince == nil { stillSince = t }
            if let since = stillSince, t - since >= config.stillTimeout, !zeroedThisStill {
                if direction != .none {
                    closePhase(at: t)
                    direction = .none
                }
                // Clearly stationary: zero the velocity once so integration
                // leftovers don't leak into the next phase.
                velocity = 0
                zeroedThisStill = true
            }
        } else {
            stillSince = nil
            zeroedThisStill = false
            if moving != direction {
                if direction != .none { closePhase(at: t) }
                direction = moving
                phaseStart = t
                phaseDisplacement = 0
                phasePeakSpeed = 0
            }
        }

        if direction != .none {
            phaseDisplacement += abs(velocity) * dt
            phasePeakSpeed = max(phasePeakSpeed, abs(velocity))
        }

        // Live count: the stack is coming back down and has covered most of
        // the rise.
        if direction == .down, let rise = pendingRise {
            let liveReturn = returned + phaseDisplacement
            let landing = phasePeakSpeed > 0
                && abs(velocity) < config.landingSpeedFraction * phasePeakSpeed
                && liveReturn >= config.returnFraction * rise.travel
            if liveReturn >= config.liveReturnFraction * rise.travel || landing {
                let amplitude = (rise.travel + liveReturn) / 2
                if amplitude >= riseThreshold {
                    registerRep(amplitude: amplitude)
                }
            }
        }
    }

    private mutating func registerRep(amplitude: Double) {
        count += 1
        if let typical = typicalTravel {
            typicalTravel = 0.7 * typical + 0.3 * amplitude
        } else {
            typicalTravel = amplitude
        }
        // The rest of this lowering belongs to the counted rep.
        pendingRise = nil
        returned = 0
    }

    private mutating func closePhase(at t: Double) {
        let travel = phaseDisplacement
        let duration = t - phaseStart
        phaseDisplacement = 0
        onPhase?(direction == .up, travel, duration, t)
        guard duration >= config.minPhaseDuration else { return }

        // Jolts and settling wobble: too small to mean anything either way.
        let noiseFloor = 0.5 * min(riseThreshold, config.firstRepMinTravel)
        guard travel >= noiseFloor else { return }

        switch direction {
        case .up:
            if let rise = pendingRise, returned < config.returnFraction * rise.travel {
                // Rise paused partway (or a second push): one rise.
                pendingRise = (rise.travel + travel, rise.at)
            } else {
                pendingRise = (travel, t)
            }
            returned = 0
        case .down:
            guard let rise = pendingRise else { return }
            // Falls can be split by pauses; they add up.
            returned += travel
            guard returned >= config.returnFraction * rise.travel else { return }
            // Leftover drift shortens the rise and lengthens the fall by
            // about the same amount, so judge the rep by their average.
            let amplitude = (rise.travel + returned) / 2
            if amplitude >= riseThreshold {
                registerRep(amplitude: amplitude)
            }
            // Either a rep or a wiggle that came back down: start over.
            pendingRise = nil
            returned = 0
        case .none:
            break
        }
    }
}
