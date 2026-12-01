import Foundation

/// One set's raw motion, recorded for tuning the rep counters.
///
/// Shared by the iPhone (weight-stack recordings) and the watch (left-wrist
/// recordings). A watch recording and a phone recording of the same set share
/// a `setID`, so they can be lined up later. Samples are column arrays: easy to
/// load in Swift tests and in Python (`numpy.array(rec["samples"]["az"])`).
struct MotionRecording: Codable, Identifiable {
    enum Source: String, Codable {
        case watch
        case phone
    }

    enum Placement: String, Codable {
        case leftWrist
        case weightStack
    }

    var formatVersion = 1
    var id = UUID()
    /// The watch set this belongs to. Nil for manual phone recordings.
    var setID: UUID?
    let source: Source
    let placement: Placement
    var exerciseName: String
    var setNumber: Int
    var weightKg: Double
    /// Reps the plan called for.
    var plannedReps: Int
    /// Reps actually done, as confirmed on the watch (or entered on the phone).
    /// Nil until confirmed -- phone stack recordings get it when the watch's
    /// recording of the same set arrives.
    var actualReps: Int?
    let startedAt: Date
    let sampleRateHz: Double
    var samples: MotionSamples
    /// What the rep counter said, when one ran live during the set.
    var countedReps: Int? = nil
}

/// CMDeviceMotion, flattened to columns. Units: seconds since the first
/// sample, g (user acceleration, gravity), rad/s (rotation rate), and the
/// attitude quaternion.
struct MotionSamples: Codable {
    var t: [Float] = []
    var ax: [Float] = []
    var ay: [Float] = []
    var az: [Float] = []
    var gx: [Float] = []
    var gy: [Float] = []
    var gz: [Float] = []
    var rx: [Float] = []
    var ry: [Float] = []
    var rz: [Float] = []
    var qw: [Float] = []
    var qx: [Float] = []
    var qy: [Float] = []
    var qz: [Float] = []

    var count: Int { t.count }
    var duration: Double { Double(t.last ?? 0) }
}

/// The parts of a recording a list needs, without keeping the samples around.
struct MotionRecordingHeader: Codable {
    var id: UUID
    var setID: UUID?
    var source: MotionRecording.Source
    var placement: MotionRecording.Placement
    var exerciseName: String
    var setNumber: Int
    var weightKg: Double
    var plannedReps: Int
    var actualReps: Int?
    var startedAt: Date
    var countedReps: Int?
}

extension MotionRecording {
    /// `20261130-183012_phone_lat-pulldown_s2_1a2b3c4d.json`
    var fileName: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let slug = exerciseName
            .lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { result, char in
                if char == "-" && result.hasSuffix("-") { return }
                result.append(char)
            }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let shortID = id.uuidString.prefix(8).lowercased()
        return "\(formatter.string(from: startedAt))_\(source.rawValue)_\(slug)_s\(setNumber)_\(shortID).json"
    }

    func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(self)
    }

    static func decode(from data: Data) -> MotionRecording? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MotionRecording.self, from: data)
    }

    /// Writes into `directory`, creating it if needed. Returns the file URL.
    @discardableResult
    func write(to directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        guard let data = encoded() else {
            throw CocoaError(.fileWriteUnknown)
        }
        let url = directory.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
        return url
    }
}

extension MotionRecordingHeader {
    static func decode(from data: Data) -> MotionRecordingHeader? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(MotionRecordingHeader.self, from: data)
    }
}
