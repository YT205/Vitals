import CoreMotion
import Foundation

/// Buffers CMDeviceMotion samples between `start()` and `stop()`.
///
/// Samples arrive on a private serial queue; the buffer is lock-guarded so
/// `stop()` and `sampleCount` are safe from the main actor. On the watch this
/// keeps running with the wrist down because an HKWorkoutSession is active.
final class MotionRecorder: @unchecked Sendable {
    static let defaultRateHz: Double = 50

    private let manager = CMMotionManager()
    private let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.name = "MotionRecorder"
        return queue
    }()

    private let lock = NSLock()
    private var buffer = MotionSamples()
    private var firstTimestamp: TimeInterval?
    private var recording = false

    private(set) var rateHz: Double = defaultRateHz

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    var isRecording: Bool {
        lock.lock(); defer { lock.unlock() }
        return recording
    }

    var sampleCount: Int {
        lock.lock(); defer { lock.unlock() }
        return buffer.count
    }

    /// Starts a fresh buffer. Returns false if device motion isn't available
    /// (e.g. the simulator).
    @discardableResult
    func start(rateHz: Double = MotionRecorder.defaultRateHz) -> Bool {
        guard manager.isDeviceMotionAvailable else { return false }
        if manager.isDeviceMotionActive {
            manager.stopDeviceMotionUpdates()
        }

        lock.lock()
        buffer = MotionSamples()
        firstTimestamp = nil
        recording = true
        self.rateHz = rateHz
        lock.unlock()

        manager.deviceMotionUpdateInterval = 1 / rateHz
        manager.startDeviceMotionUpdates(to: queue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.append(motion)
        }
        return true
    }

    /// Stops and hands back everything recorded since `start()`.
    func stop() -> MotionSamples {
        manager.stopDeviceMotionUpdates()
        lock.lock(); defer { lock.unlock() }
        recording = false
        let samples = buffer
        buffer = MotionSamples()
        firstTimestamp = nil
        return samples
    }

    private func append(_ motion: CMDeviceMotion) {
        lock.lock(); defer { lock.unlock() }
        guard recording else { return }
        let first = firstTimestamp ?? motion.timestamp
        firstTimestamp = first

        buffer.t.append(Float(motion.timestamp - first))
        buffer.ax.append(Float(motion.userAcceleration.x))
        buffer.ay.append(Float(motion.userAcceleration.y))
        buffer.az.append(Float(motion.userAcceleration.z))
        buffer.gx.append(Float(motion.gravity.x))
        buffer.gy.append(Float(motion.gravity.y))
        buffer.gz.append(Float(motion.gravity.z))
        buffer.rx.append(Float(motion.rotationRate.x))
        buffer.ry.append(Float(motion.rotationRate.y))
        buffer.rz.append(Float(motion.rotationRate.z))
        let q = motion.attitude.quaternion
        buffer.qw.append(Float(q.w))
        buffer.qx.append(Float(q.x))
        buffer.qy.append(Float(q.y))
        buffer.qz.append(Float(q.z))
    }
}
