import Foundation
import Observation
import SwiftData
import UIKit

/// Live rep counting with the iPhone on the weight stack, during a workout
/// run on the phone (no watch). Starts when a set of a Stack exercise
/// starts; the counted reps fill the set when you tap Done.
///
/// Every counted set is also saved as a motion recording (with the count)
/// so the counter can be re-tuned on real sets; the final reps are filled
/// in when the workout is finished.
@MainActor
@Observable
final class StackCountingService {
    static let shared = StackCountingService()

    /// What the coach wants from this set, shown under the count.
    struct CoachGoal {
        let goalReps: Int
        let lastReps: Int
        let topOfRange: Int
        /// Heavier day: first session at the new weight.
        let bump: Bool
    }

    struct Active {
        let coach: CoachGoal?
        let entry: SetEntry
        let exerciseName: String
        let setNumber: Int
        let plannedReps: Int
        let weightKg: Double
        let startedAt: Date
    }

    enum Result {
        /// Done: fill the reps (if any were counted) and finish the set.
        case finish(SetEntry, count: Int)
        /// Play was pressed by mistake: un-start the set.
        case cancelSet(SetEntry)
    }

    private(set) var active: Active?
    /// Live count for the active set.
    private(set) var count = 0
    /// Held from Done until the presenting view applies it after the
    /// full-screen counter has dismissed (never mutate the list mid-dismiss).
    private var pendingResult: Result?

    var isCounting: Bool { active != nil }

    private let recorder = MotionRecorder()
    private let box = CounterBox()
    /// This workout's recordings, waiting for the final rep counts.
    private var unconfirmed: [(entry: SetEntry, url: URL)] = []

    private init() {}

    static func mode(for entry: SetEntry, context: ModelContext) -> RepCountingMode {
        let exercises = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
        return exercises
            .first { $0.name.caseInsensitiveCompare(entry.exerciseName) == .orderedSame }?
            .repCountingMode ?? .off
    }

    /// Starts counting if this set's exercise is set to Stack. Returns
    /// whether counting started (false on the simulator: no motion sensors).
    @discardableResult
    func startIfStack(_ entry: SetEntry, context: ModelContext, coach: CoachGoal? = nil) -> Bool {
        if active != nil { cancel() }
        guard Self.mode(for: entry, context: context) == .stack, recorder.isAvailable else {
            return false
        }

        box.reset()
        count = 0
        recorder.onFrame = { [box, weak self] frame in
            guard let newCount = box.process(frame) else { return }
            Task { @MainActor in self?.count = newCount }
        }
        guard recorder.start() else { return false }

        active = Active(
            coach: coach,
            entry: entry,
            exerciseName: entry.exerciseName,
            setNumber: entry.setNumber,
            plannedReps: entry.reps,
            weightKg: entry.weightKg,
            startedAt: .now
        )
        // It's lying on the stack: keep the count visible.
        UIApplication.shared.isIdleTimerDisabled = true
        return true
    }

    /// Done: stop and hold the count for `takeResult()`.
    func stopForFinish() {
        guard let active else { return }
        let finalCount = stop(saving: active)
        pendingResult = .finish(active.entry, count: finalCount)
    }

    /// Cancel Set: stop, discard the recording, and un-start the set.
    func cancelSet() {
        guard let active else { return }
        stop(saving: active, keepRecording: false)
        pendingResult = .cancelSet(active.entry)
    }

    /// "Count manually": stop without touching the set.
    func cancel() {
        guard let active else { return }
        stop(saving: active)
    }

    func takeResult() -> Result? {
        defer { pendingResult = nil }
        return pendingResult
    }

    @discardableResult
    private func stop(saving active: Active, keepRecording: Bool = true) -> Int {
        let samples = recorder.stop()
        recorder.onFrame = nil
        let finalCount = box.count
        self.active = nil
        UIApplication.shared.isIdleTimerDisabled = false

        if keepRecording, samples.count > 0 {
            let recording = MotionRecording(
                source: .phone,
                placement: .weightStack,
                exerciseName: active.exerciseName,
                setNumber: active.setNumber,
                weightKg: active.weightKg,
                plannedReps: active.plannedReps,
                actualReps: nil,
                startedAt: active.startedAt,
                sampleRateHz: recorder.rateHz,
                samples: samples,
                countedReps: finalCount
            )
            if let url = try? recording.write(to: MotionRecordingStore.directory) {
                unconfirmed.append((active.entry, url))
            }
        }
        return finalCount
    }

    // MARK: - Workout end

    /// Workout finished: write each counted set's final reps (after any
    /// corrections) into its recording.
    func confirmRecordings() {
        if let active { stop(saving: active) }
        for (entry, url) in unconfirmed {
            guard !entry.isDeleted, entry.modelContext != nil,
                  let data = try? Data(contentsOf: url),
                  var recording = MotionRecording.decode(from: data) else { continue }
            recording.actualReps = entry.reps
            recording.weightKg = entry.weightKg
            if let updated = recording.encoded() {
                try? updated.write(to: url, options: .atomic)
            }
        }
        unconfirmed = []
        MotionRecordingStore.shared.refresh()
    }

    /// Workout discarded: recordings stay, without confirmed reps.
    func forgetPending() {
        if let active { stop(saving: active) }
        unconfirmed = []
        MotionRecordingStore.shared.refresh()
    }
}

/// The counter, fed on the motion queue.
private final class CounterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var counter = StackRepCounter()

    var count: Int {
        lock.lock(); defer { lock.unlock() }
        return counter.count
    }

    func reset() {
        lock.lock(); defer { lock.unlock() }
        counter = StackRepCounter()
    }

    /// Returns the new count when it went up.
    func process(_ frame: MotionFrame) -> Int? {
        lock.lock(); defer { lock.unlock() }
        let increased = counter.process(
            t: frame.t,
            userAcceleration: frame.userAcceleration,
            gravity: frame.gravity
        )
        return increased ? counter.count : nil
    }
}
