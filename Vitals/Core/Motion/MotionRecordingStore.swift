import Foundation
import Observation

/// The phone's collection of motion recordings: watch (left wrist) files
/// arriving over WatchConnectivity and stack recordings made on this phone.
///
/// Lives in Documents/MotionRecordings, which is visible in the Files app
/// (On My iPhone › Vitals) so recordings can be AirDropped to a Mac for
/// tuning the rep counters.
@MainActor
@Observable
final class MotionRecordingStore {
    static let shared = MotionRecordingStore()

    struct Entry: Identifiable {
        let url: URL
        let header: MotionRecordingHeader
        var id: URL { url }
    }

    /// Newest first.
    private(set) var entries: [Entry] = []

    private init() {
        refresh()
    }

    nonisolated static var directory: URL {
        URL.documentsDirectory.appendingPathComponent("MotionRecordings", isDirectory: true)
    }

    var urls: [URL] { entries.map(\.url) }

    func refresh() {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(
            at: Self.directory,
            includingPropertiesForKeys: nil
        )) ?? []
        entries = files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let header = MotionRecordingHeader.decode(from: data) else { return nil }
                return Entry(url: url, header: header)
            }
            .sorted { $0.header.startedAt > $1.header.startedAt }
    }

    // MARK: - Saving

    /// Saves a recording made on this phone. If the watch's recording of the
    /// same set already arrived, its confirmed reps and weight are copied in.
    func save(_ recording: MotionRecording) throws {
        var recording = recording
        if recording.actualReps == nil, let setID = recording.setID,
           let watch = entries.first(where: {
               $0.header.source == .watch && $0.header.setID == setID
           }) {
            recording.actualReps = watch.header.actualReps
            recording.weightKg = watch.header.weightKg
        }
        try recording.write(to: Self.directory)
        refresh()
    }

    /// Moves a received watch file into the store. Must run synchronously in
    /// the WCSession delegate callback: the system deletes the file after.
    nonisolated static func importFile(at source: URL) -> URL? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent(source.lastPathComponent)
            if fm.fileExists(atPath: destination.path) {
                try fm.removeItem(at: destination)
            }
            try fm.moveItem(at: source, to: destination)
            return destination
        } catch {
            return nil
        }
    }

    /// After a watch file lands: fill in the confirmed reps/weight on this
    /// phone's stack recording of the same set, if there is one.
    func didImportWatchRecording(at url: URL) {
        refresh()
        guard let data = try? Data(contentsOf: url),
              let watch = MotionRecordingHeader.decode(from: data),
              let setID = watch.setID else { return }

        for entry in entries where entry.header.source == .phone && entry.header.setID == setID {
            guard let data = try? Data(contentsOf: entry.url),
                  var phone = MotionRecording.decode(from: data) else { continue }
            phone.actualReps = watch.actualReps
            phone.weightKg = watch.weightKg
            if let updated = phone.encoded() {
                try? updated.write(to: entry.url, options: .atomic)
            }
        }
        refresh()
    }

    // MARK: - Deleting

    func delete(_ entry: Entry) {
        try? FileManager.default.removeItem(at: entry.url)
        refresh()
    }

    func deleteAll() {
        for entry in entries {
            try? FileManager.default.removeItem(at: entry.url)
        }
        refresh()
    }
}
