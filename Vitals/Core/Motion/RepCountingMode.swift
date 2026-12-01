import Foundation

/// How an exercise's reps get counted. Chosen per exercise in the workout
/// editor; shared with the watch, which runs the counting.
enum RepCountingMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Typed in by hand.
    case off
    /// The watch's motion sensors (left wrist). For free weights like the
    /// incline dumbbell press.
    case wrist
    /// The iPhone sitting on the weight stack's top plate.
    case stack

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .wrist: "Watch (wrist)"
        case .stack: "iPhone on stack"
        }
    }

    /// Fits the editor's header pill.
    var shortLabel: String {
        switch self {
        case .off: "Manual"
        case .wrist: "Wrist"
        case .stack: "Stack"
        }
    }

    var systemImage: String {
        switch self {
        case .off: "hand.tap"
        case .wrist: "applewatch"
        case .stack: "square.stack.3d.up"
        }
    }
}
