import Foundation
import HealthKit
import Observation
import SwiftUI

/// Runs the live workout on the watch: an `HKWorkoutSession` (which keeps the
/// app alive with the wrist down and streams real sensor data) plus the same
/// set/rest/overtime dial the phone uses, date-anchored.
///
/// Sets are counted, not itemized -- the per-set weight/reps plan lives on the
/// phone until WatchConnectivity sync exists. The finished workout lands in
/// Apple Health either way, so both devices see it.
@MainActor
@Observable
final class WatchWorkoutManager: NSObject {
    static let shared = WatchWorkoutManager()

    private let healthStore = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    // MARK: - Published state

    private(set) var isRunning = false
    /// HKWorkoutSession paused: duration and calories stop accruing.
    private(set) var isPaused = false
    /// The finish screen (effort / save / discard / cancel) is showing.
    var finishPromptShown = false
    private(set) var startDate: Date?
    private(set) var workoutTitle = ""

    /// Live metrics from the workout builder.
    private(set) var heartRate: Double = 0
    private(set) var activeEnergy: Double = 0

    /// One performed set, born from the template plan and edited in place.
    struct PerformedSet: Identifiable {
        let id = UUID()
        let exerciseName: String
        let muscleGroupRaw: String
        let exerciseOrder: Int
        let setNumber: Int
        var weightKg: Double
        var reps: Int
        var durationSeconds: Double = 0
        var isDone = false
        let restSeconds: Int
        /// The plan's rep target, kept even after `reps` is corrected.
        var plannedReps = 0
        /// How this exercise's reps are counted (set in the phone editor).
        var countingMode: RepCountingMode = .off
        /// Coach goal for this set (nil without a rep range).
        var goalReps: Int? = nil
        /// Coach weight on a bump day (top of range reached last time).
        var goalWeightKg: Double? = nil
    }

    /// Every set of the session, in plan order.
    private(set) var sets: [PerformedSet] = []
    /// Index of the set currently up (next to do, or being done).
    private(set) var currentIndex = 0

    /// Set/rest dial, same phases as the phone.
    enum Phase: Equatable { case idle, set, rest, overtime }
    private(set) var phase: Phase = .idle
    private(set) var setElapsed = 0
    private(set) var restRemaining = 0
    private(set) var restTotal = 0
    private(set) var overtimeSeconds = 0

    var errorMessage: String?

    private var setAnchor: Date?
    private var restEndsAt: Date?
    private var tickTask: Task<Void, Never>?

    // MARK: - Motion recording (rep-counting data collection)

    /// UserDefaults key for the "Record motion" toggle. Defaults to on while
    /// rep counting is being tuned.
    static let recordMotionKey = "motion.recordSets"

    static var recordMotionEnabled: Bool {
        UserDefaults.standard.object(forKey: recordMotionKey) as? Bool ?? true
    }

    private let motionRecorder = MotionRecorder()
    /// True while the current set's wrist motion is being recorded.
    private(set) var isRecordingMotion = false
    private var motionSetStartedAt: Date?

    /// Finished sets' raw motion, held until the workout ends so the rep and
    /// weight values written into each file are the final, corrected ones.
    private var pendingMotion: [UUID: (startedAt: Date, samples: MotionSamples)] = [:]

    // MARK: - Derived session state

    var currentSet: PerformedSet? {
        sets.indices.contains(currentIndex) ? sets[currentIndex] : nil
    }

    var doneCount: Int { sets.filter(\.isDone).count }

    var totalVolumeKg: Double {
        sets.filter(\.isDone).reduce(0) { $0 + $1.weightKg * Double($1.reps) }
    }

    var totalSetSeconds: Double {
        sets.reduce(0) { $0 + $1.durationSeconds }
    }

    var allDone: Bool { !sets.isEmpty && sets.allSatisfy(\.isDone) }

    /// The sets belonging to the current exercise, for the position bar.
    var currentExerciseSets: [PerformedSet] {
        guard let current = currentSet else { return [] }
        return sets.filter { $0.exerciseName == current.exerciseName }
    }

    func updateSet(id: UUID, weightKg: Double? = nil, reps: Int? = nil) {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { return }
        if let weightKg { sets[index].weightKg = weightKg }
        if let reps { sets[index].reps = reps }
    }

    private override init() {
        super.init()
    }

    // MARK: - Elapsed

    /// Active time, excluding pauses (the builder tracks pause events).
    var elapsedSeconds: TimeInterval {
        if let builder { return builder.elapsedTime(at: .now) }
        guard let startDate else { return 0 }
        return Date.now.timeIntervalSince(startDate)
    }

    /// Under 10 minutes: probably a false start, so discarding is offered.
    var isShortWorkout: Bool { elapsedSeconds < 10 * 60 }

    var elapsedText: String {
        guard startDate != nil else { return "0:00" }
        let total = Int(elapsedSeconds)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    var dialProgress: Double {
        switch phase {
        case .idle: 0
        case .set: Double(setElapsed % 60) / 60
        case .rest: restTotal > 0 ? Double(restTotal - restRemaining) / Double(restTotal) : 0
        case .overtime: Double(overtimeSeconds % 60) / 60
        }
    }

    var dialTint: Color {
        switch phase {
        case .idle: .gray
        case .set: .green
        case .rest: .blue
        case .overtime: .orange
        }
    }

    var dialText: String {
        switch phase {
        case .idle: "--"
        case .set: format(setElapsed)
        case .rest: format(restRemaining)
        case .overtime: "+" + format(overtimeSeconds)
        }
    }

    var dialCaption: String {
        switch phase {
        case .idle: "Ready"
        case .set: "In set"
        case .rest: "Rest"
        case .overtime: "Over"
        }
    }

    private func format(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    // MARK: - Workout lifecycle

    func requestAuthorization() async {
        let read: Set<HKObjectType> = [
            HKQuantityType.quantityType(forIdentifier: .heartRate),
            HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned),
        ].compactMap { $0 }.reduce(into: []) { $0.insert($1) }

        var share: Set<HKSampleType> = [HKObjectType.workoutType()]
        if let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
            share.insert(energy)
        }
        // Effort 1–10 from the finish screen, linked to the workout.
        if let effort = HKQuantityType.quantityType(forIdentifier: .workoutEffortScore) {
            share.insert(effort)
        }

        try? await healthStore.requestAuthorization(toShare: share, read: read)
    }

    /// The plan flattened into the session's set list, in order, with coach
    /// targets attached.
    private static func plannedSets(from template: SyncTemplate) -> [PerformedSet] {
        var flattened: [PerformedSet] = []
        for (order, item) in template.items.enumerated() {
            // Coach targets from the synced plan (= last time's numbers).
            let advice = RepRange(low: item.repRangeLow, high: item.repRangeHigh).map { range in
                ProgressionCoach.advise(
                    last: item.sets.map {
                        .init(setNumber: $0.setNumber, weightKg: $0.weightKg, reps: $0.reps)
                    },
                    range: range,
                    stepKg: item.weightStepKg ?? 0
                )
            }
            for planSet in item.sets.sorted(by: { $0.setNumber < $1.setNumber }) {
                let target = advice?.target(forSet: planSet.setNumber)
                flattened.append(
                    PerformedSet(
                        exerciseName: item.exerciseName,
                        muscleGroupRaw: item.muscleGroupRaw,
                        exerciseOrder: order,
                        setNumber: planSet.setNumber,
                        weightKg: planSet.weightKg,
                        reps: planSet.reps,
                        restSeconds: item.restSeconds,
                        plannedReps: planSet.reps,
                        countingMode: item.repCountingMode,
                        goalReps: target?.reps,
                        goalWeightKg: advice?.bump == true ? target?.weightKg : nil
                    )
                )
            }
        }
        return flattened
    }

    #if DEBUG
    /// Simulator layout checks only: a running workout without HealthKit.
    func startPreview(template: SyncTemplate) {
        workoutTitle = template.name
        sets = Self.plannedSets(from: template)
        currentIndex = 0
        startDate = .now.addingTimeInterval(-372)
        isRunning = true
        phase = .idle
    }
    #endif

    /// Starts a session from one of the phone's synced templates. There is no
    /// blank-workout path on purpose: plans are made on the phone.
    func startWorkout(template: SyncTemplate) async {
        guard !isRunning else { return }
        errorMessage = nil

        let flattened = Self.plannedSets(from: template)
        guard !flattened.isEmpty else {
            errorMessage = "This workout has no sets. Add some on your iPhone."
            return
        }

        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .traditionalStrengthTraining
        configuration.locationType = .indoor

        do {
            let session = try HKWorkoutSession(
                healthStore: healthStore,
                configuration: configuration
            )
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(
                healthStore: healthStore,
                workoutConfiguration: configuration
            )
            session.delegate = self
            builder.delegate = self

            self.session = session
            self.builder = builder

            let start = Date.now
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)

            workoutTitle = template.name
            sets = flattened
            currentIndex = 0
            startDate = start
            isRunning = true
            phase = .idle
        } catch {
            errorMessage = "Couldn't start the workout: \(error.localizedDescription)"
        }
    }

    /// Saves the workout to Health (with effort, if given) and sends the
    /// performed sets to the phone.
    func finishWorkout(effortScore: Int?) async {
        guard let session, let builder else { return }
        if phase == .set { cancelMotionRecording() }
        goIdle()
        stopTicking()

        let start = startDate ?? .now
        let end = Date.now
        session.end()
        do {
            try await builder.endCollection(at: end)
            if let workout = try await builder.finishWorkout(), let effortScore {
                // Not fatal if it fails: the workout is already saved.
                try? await HealthKitService.shared.relateEffort(effortScore, to: workout)
            }
        } catch {
            errorMessage = "Saving to Health failed: \(error.localizedDescription)"
        }

        // Ship the performed sets back to the phone: history, progress charts
        // and plan write-back all happen there.
        let performed = sets.filter { $0.isDone && ($0.weightKg > 0 || $0.reps > 0) }
        if !performed.isEmpty {
            var finished = SyncFinishedWorkout(
                title: workoutTitle,
                startedAt: start,
                endedAt: end,
                sets: performed.map {
                    SyncPerformedSet(
                        exerciseName: $0.exerciseName,
                        muscleGroupRaw: $0.muscleGroupRaw,
                        exerciseOrder: $0.exerciseOrder,
                        setNumber: $0.setNumber,
                        weightKg: $0.weightKg,
                        reps: $0.reps,
                        durationSeconds: $0.durationSeconds,
                        restSeconds: $0.restSeconds
                    )
                }
            )
            finished.effortScore = effortScore
            WatchSyncService.shared.sendFinishedWorkout(finished)
        }
        flushMotionRecordings()
        resetState()
    }

    /// Throws the workout away: nothing saved to Health or sent to the phone.
    func discardWorkout() async {
        guard let session, let builder else { return }
        if phase == .set { cancelMotionRecording() }
        goIdle()
        stopTicking()
        session.end()
        try? await builder.endCollection(at: .now)
        builder.discardWorkout()
        pendingMotion = [:]
        resetState()
    }

    func pause() {
        guard isRunning, !isPaused else { return }
        session?.pause()
        isPaused = true
        Haptics.light()
    }

    func resume() {
        guard isRunning, isPaused else { return }
        session?.resume()
        isPaused = false
        Haptics.light()
    }

    private func resetState() {
        self.session = nil
        self.builder = nil
        isRunning = false
        isPaused = false
        finishPromptShown = false
        startDate = nil
        workoutTitle = ""
        heartRate = 0
        activeEnergy = 0
        sets = []
        currentIndex = 0
    }

    /// Skip ahead or go back: the next set becomes the first unfinished set
    /// of this exercise. Not while a set is running.
    func jump(toExercise name: String) {
        guard phase != .set,
              let index = sets.indices.first(where: { sets[$0].exerciseName == name && !sets[$0].isDone })
        else { return }
        currentIndex = index
        Haptics.light()
    }

    // MARK: - Set flow

    func startSet() {
        guard currentSet != nil else { return }
        setAnchor = .now
        restEndsAt = nil
        setElapsed = 0
        restRemaining = 0
        overtimeSeconds = 0
        phase = .set
        Haptics.light()
        startTicking()
        startMotionRecording()
    }

    func endSet() {
        guard phase == .set, let index = sets.indices.contains(currentIndex)
            ? currentIndex : nil else { return }

        if let anchor = setAnchor {
            sets[index].durationSeconds = Date.now.timeIntervalSince(anchor)
        }
        finishMotionRecording(for: sets[index])
        sets[index].isDone = true
        let restSeconds = sets[index].restSeconds
        setAnchor = nil
        Haptics.stageComplete()

        advanceToNextUndone()

        if allDone {
            goIdle()
        } else if restSeconds > 0 {
            restTotal = restSeconds
            restRemaining = restSeconds
            restEndsAt = Date.now.addingTimeInterval(TimeInterval(restSeconds))
            phase = .rest
            startTicking()
        } else {
            goIdle()
        }
    }

    private func advanceToNextUndone() {
        if let next = sets.indices.first(where: { $0 > currentIndex && !sets[$0].isDone }) {
            currentIndex = next
        } else if let anyUndone = sets.indices.first(where: { !sets[$0].isDone }) {
            currentIndex = anyUndone
        }
    }

    func skipRest() {
        goIdle()
    }

    private func goIdle() {
        phase = .idle
        setAnchor = nil
        restEndsAt = nil
        setElapsed = 0
        restRemaining = 0
        restTotal = 0
        overtimeSeconds = 0
    }

    // MARK: - Motion recording

    private func motionEvent(_ kind: SyncMotionEvent.Kind, for set: PerformedSet) -> SyncMotionEvent {
        SyncMotionEvent(
            kind: kind,
            setID: set.id,
            exerciseName: set.exerciseName,
            setNumber: set.setNumber,
            weightKg: set.weightKg,
            plannedReps: set.plannedReps
        )
    }

    private func startMotionRecording() {
        guard let current = currentSet else { return }
        // The phone may be on the stack even if wrist recording is off.
        WatchSyncService.shared.sendMotionEvent(motionEvent(.start, for: current))

        guard Self.recordMotionEnabled else { return }
        if motionRecorder.isRecording { _ = motionRecorder.stop() }
        isRecordingMotion = motionRecorder.start()
        motionSetStartedAt = isRecordingMotion ? .now : nil
    }

    private func finishMotionRecording(for set: PerformedSet) {
        WatchSyncService.shared.sendMotionEvent(motionEvent(.stop, for: set))

        guard isRecordingMotion else { return }
        let samples = motionRecorder.stop()
        isRecordingMotion = false
        if samples.count > 0, let started = motionSetStartedAt {
            pendingMotion[set.id] = (started, samples)
        }
        motionSetStartedAt = nil
    }

    private func cancelMotionRecording() {
        if let current = currentSet {
            WatchSyncService.shared.sendMotionEvent(motionEvent(.cancel, for: current))
        }
        if motionRecorder.isRecording { _ = motionRecorder.stop() }
        isRecordingMotion = false
        motionSetStartedAt = nil
    }

    /// Where recordings wait for transfer. Files are removed once delivered.
    private static var outboxDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("MotionOutbox", isDirectory: true)
    }

    /// Writes one file per completed, recorded set using its final reps and
    /// weight, and queues them for the phone.
    private func flushMotionRecordings() {
        defer { pendingMotion = [:] }
        for set in sets where set.isDone {
            guard let pending = pendingMotion[set.id] else { continue }
            let recording = MotionRecording(
                setID: set.id,
                source: .watch,
                placement: .leftWrist,
                exerciseName: set.exerciseName,
                setNumber: set.setNumber,
                weightKg: set.weightKg,
                plannedReps: set.plannedReps,
                actualReps: set.reps,
                startedAt: pending.startedAt,
                sampleRateHz: motionRecorder.rateHz,
                samples: pending.samples
            )
            do {
                let url = try recording.write(to: Self.outboxDirectory)
                WatchSyncService.shared.transferMotionRecording(
                    at: url,
                    setID: set.id,
                    actualReps: set.reps
                )
            } catch {
                errorMessage = "Couldn't save motion data: \(error.localizedDescription)"
            }
        }
    }

    // MARK: - Clock (date-anchored, same as the phone)

    private func startTicking() {
        refreshFromAnchors()
        guard tickTask == nil else { return }
        tickTask = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                guard let self else { return }
                if self.phase == .idle {
                    self.tickTask = nil
                    return
                }
                self.refreshFromAnchors()
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func refreshFromAnchors() {
        switch phase {
        case .idle:
            break
        case .set:
            setElapsed = max(0, Int(Date.now.timeIntervalSince(setAnchor ?? .now)))
        case .rest:
            let remaining = Int((restEndsAt?.timeIntervalSinceNow ?? 0).rounded(.up))
            if remaining > 0 {
                restRemaining = remaining
            } else {
                restRemaining = 0
                phase = .overtime
                refreshFromAnchors()
                Haptics.routineComplete()
            }
        case .overtime:
            overtimeSeconds = max(0, Int(-(restEndsAt?.timeIntervalSinceNow ?? 0)))
        }
    }
}

// MARK: - HealthKit delegates

extension WatchWorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        // Keep the Pause/Resume button honest if the system changes state.
        Task { @MainActor in
            self.isPaused = toState == .paused
        }
    }

    nonisolated func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didFailWithError error: Error
    ) {
        Task { @MainActor in
            self.errorMessage = error.localizedDescription
        }
    }
}

extension WatchWorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilder(
        _ workoutBuilder: HKLiveWorkoutBuilder,
        didCollectDataOf collectedTypes: Set<HKSampleType>
    ) {
        for type in collectedTypes {
            guard let quantityType = type as? HKQuantityType,
                  let statistics = workoutBuilder.statistics(for: quantityType) else {
                continue
            }

            let identifier = HKQuantityTypeIdentifier(rawValue: quantityType.identifier)
            switch identifier {
            case .heartRate:
                let unit = HKUnit.count().unitDivided(by: .minute())
                let value = statistics.mostRecentQuantity()?.doubleValue(for: unit) ?? 0
                Task { @MainActor in self.heartRate = value }
            case .activeEnergyBurned:
                let value = statistics.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                Task { @MainActor in self.activeEnergy = value }
            default:
                break
            }
        }
    }

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
