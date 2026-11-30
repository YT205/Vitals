import Foundation
import Observation

/// Records the weight stack's motion with the phone sitting on the top plate.
///
/// While the Stack Recorder screen is open ("armed"), set start/stop messages
/// from the watch drive recording automatically, and the confirmed rep count
/// is filled in when the watch's own recording of the set arrives. Manual
/// start/stop works without the watch.
@MainActor
@Observable
final class StackRecorder {
    static let shared = StackRecorder()

    struct ActiveSet {
        var setID: UUID?
        var exerciseName: String
        var setNumber: Int
        var weightKg: Double
        var plannedReps: Int
        var startedAt: Date
        var fromWatch: Bool
    }

    private(set) var isArmed = false
    private(set) var active: ActiveSet?
    /// A manual recording waiting for its rep count.
    private(set) var awaitingReps: (set: ActiveSet, samples: MotionSamples)?
    /// Last thing that happened, for the screen's status line.
    private(set) var lastStatus: String?
    /// Exercise of the most recent watch set, to prefill manual recording.
    private(set) var lastExerciseName = ""

    private let recorder = MotionRecorder()

    var isAvailable: Bool { recorder.isAvailable }
    var sampleCount: Int { recorder.sampleCount }

    private init() {}

    func arm() {
        isArmed = true
    }

    /// Leaving the screen abandons anything in flight.
    func disarm() {
        if active != nil {
            _ = recorder.stop()
            active = nil
        }
        awaitingReps = nil
        isArmed = false
    }

    // MARK: - Watch-driven

    /// Returns whether the event was picked up (sent back to the watch).
    func handle(_ event: SyncMotionEvent) -> Bool {
        guard isArmed else { return false }
        switch event.kind {
        case .start:
            if active != nil { finish() }
            awaitingReps = nil
            lastExerciseName = event.exerciseName
            begin(ActiveSet(
                setID: event.setID,
                exerciseName: event.exerciseName,
                setNumber: event.setNumber,
                weightKg: event.weightKg,
                plannedReps: event.plannedReps,
                startedAt: .now,
                fromWatch: true
            ))
        case .stop:
            if active?.setID == event.setID { finish() }
        case .cancel:
            if active?.setID == event.setID {
                _ = recorder.stop()
                active = nil
                lastStatus = "Set cancelled on watch"
            }
        }
        return true
    }

    // MARK: - Manual

    func startManual(exerciseName: String, setNumber: Int) {
        guard active == nil else { return }
        awaitingReps = nil
        begin(ActiveSet(
            exerciseName: exerciseName.isEmpty ? "Unnamed" : exerciseName,
            setNumber: setNumber,
            weightKg: 0,
            plannedReps: 0,
            startedAt: .now,
            fromWatch: false
        ))
    }

    func stopManual() {
        guard let set = active, !set.fromWatch else { return }
        let samples = recorder.stop()
        active = nil
        awaitingReps = (set, samples)
    }

    func saveManual(reps: Int) {
        guard let pending = awaitingReps else { return }
        awaitingReps = nil
        save(pending.set, samples: pending.samples, actualReps: reps)
    }

    func discardManual() {
        awaitingReps = nil
        lastStatus = "Discarded"
    }

    // MARK: - Internals

    private func begin(_ set: ActiveSet) {
        guard recorder.start() else {
            lastStatus = "Motion sensors unavailable"
            return
        }
        active = set
        lastStatus = nil
    }

    private func finish() {
        guard let set = active else { return }
        let samples = recorder.stop()
        active = nil
        save(set, samples: samples, actualReps: nil)
    }

    private func save(_ set: ActiveSet, samples: MotionSamples, actualReps: Int?) {
        guard samples.count > 0 else {
            lastStatus = "No samples recorded"
            return
        }
        let recording = MotionRecording(
            setID: set.setID,
            source: .phone,
            placement: .weightStack,
            exerciseName: set.exerciseName,
            setNumber: set.setNumber,
            weightKg: set.weightKg,
            plannedReps: set.plannedReps,
            actualReps: actualReps,
            startedAt: set.startedAt,
            sampleRateHz: recorder.rateHz,
            samples: samples
        )
        do {
            try MotionRecordingStore.shared.save(recording)
            let seconds = Int(samples.duration.rounded())
            lastStatus = "Saved \(set.exerciseName) · set \(set.setNumber) · \(seconds)s"
        } catch {
            lastStatus = "Save failed: \(error.localizedDescription)"
        }
    }
}
