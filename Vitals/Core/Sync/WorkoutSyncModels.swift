import Foundation

// The wire format between iPhone and watch. Plain Codable structs, versioned
// by key, so either side can evolve without SwiftData models crossing devices.
//
// Phone -> watch: the full template library plus unit preferences, sent as
// WCSession application context (latest state wins, delivered even if the
// watch app was closed).
// Watch -> phone: each finished workout, sent as queued user info (survives
// the phone being unreachable mid-workout).

enum SyncKeys {
    static let templates = "templates"
    static let weightUnit = "weightUnit"
    static let volumeUnit = "volumeUnit"
    static let waterGoalML = "waterGoalML"
    static let pushedAt = "pushedAt"
    static let finishedWorkout = "finishedWorkout"
    /// Watch -> phone live message asking for an immediate library reply.
    static let requestTemplates = "requestTemplates"
    /// Watch -> phone live message: a set started/stopped (motion recording).
    static let motionEvent = "motionEvent"
    /// Phone -> watch reply: whether the stack recorder picked the event up.
    static let motionArmed = "motionArmed"
    /// File-transfer metadata: the watch set a motion recording belongs to.
    static let motionSetID = "motionSetID"
    static let motionActualReps = "motionActualReps"
    /// Phone -> watch: record wrist motion during sets (Rep Counting Lab).
    static let recordWristMotion = "recordWristMotion"
}

// MARK: - Phone -> Watch

struct SyncTemplate: Codable, Identifiable, Hashable {
    var id: String { name }
    let name: String
    let sortOrder: Int
    let items: [SyncTemplateItem]
}

struct SyncTemplateItem: Codable, Hashable {
    let exerciseName: String
    let muscleGroupRaw: String
    let restSeconds: Int
    let sets: [SyncPlanSet]
    /// `RepCountingMode` raw value. Optional + raw string so older payloads
    /// and future modes both decode.
    var repCountingModeRaw: String? = nil
    /// Coach rep range and weight step (kg). Optional for back-compat.
    var repRangeLow: Int? = nil
    var repRangeHigh: Int? = nil
    var weightStepKg: Double? = nil

    var repCountingMode: RepCountingMode {
        repCountingModeRaw.flatMap(RepCountingMode.init(rawValue:)) ?? .off
    }
}

struct SyncPlanSet: Codable, Hashable {
    let setNumber: Int
    let reps: Int
    let weightKg: Double
}

// MARK: - Watch -> Phone

struct SyncFinishedWorkout: Codable {
    let title: String
    let startedAt: Date
    let endedAt: Date
    let sets: [SyncPerformedSet]
    /// Effort 1–10 chosen on the watch's finish screen (already in Health).
    var effortScore: Int? = nil
}

struct SyncPerformedSet: Codable {
    let exerciseName: String
    let muscleGroupRaw: String
    let exerciseOrder: Int
    let setNumber: Int
    let weightKg: Double
    let reps: Int
    let durationSeconds: Double
    let restSeconds: Int
}

// MARK: - Motion recording (rep-counting data collection)

/// Sent live from the watch when a set starts or stops, so a phone sitting on
/// the weight stack can record the same set.
struct SyncMotionEvent: Codable {
    enum Kind: String, Codable {
        case start
        case stop
        /// The set was abandoned (workout ended mid-set): discard.
        case cancel
    }

    let kind: Kind
    let setID: UUID
    let exerciseName: String
    let setNumber: Int
    let weightKg: Double
    let plannedReps: Int
}

// MARK: - Coding helpers

enum SyncCoder {
    static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }
}
