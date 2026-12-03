import Foundation
import Observation

/// App-wide preferences, persisted in `UserDefaults`.
///
/// Injected into the environment by `VitalsApp` so any view can read or change
/// it. Add a new preference by adding a stored property plus a key -- the
/// `didSet` writes it through automatically.
@Observable
final class AppSettings {
    enum WeightUnit: String, CaseIterable, Identifiable, Sendable {
        case pounds
        case kilograms

        var id: String { rawValue }
        var label: String { self == .pounds ? "lb" : "kg" }

        /// Multiplier from this unit to kilograms (the canonical storage unit).
        var toKilograms: Double { self == .pounds ? 0.453_592_37 : 1 }
    }

    enum VolumeUnit: String, CaseIterable, Identifiable, Sendable {
        case ounces
        case millilitres

        var id: String { rawValue }
        var label: String { self == .ounces ? "fl oz" : "mL" }

        /// Multiplier from this unit to millilitres (the canonical storage unit).
        var toMillilitres: Double { self == .ounces ? 29.573_53 : 1 }
    }

    enum Appearance: String, CaseIterable, Identifiable, Sendable {
        case system
        case light
        case dark

        var id: String { rawValue }

        var label: String {
            switch self {
            case .system: "System"
            case .light: "Light"
            case .dark: "Dark"
            }
        }
    }

    private enum Key {
        static let weightUnit = "settings.weightUnit"
        static let volumeUnit = "settings.volumeUnit"
        static let dailyWaterGoalML = "settings.dailyWaterGoalML"
        static let waterRemindersEnabled = "settings.waterRemindersEnabled"
        static let reminderStartHour = "settings.reminderStartHour"
        static let reminderEndHour = "settings.reminderEndHour"
        static let reminderIntervalMinutes = "settings.reminderIntervalMinutes"
        static let hiddenVitals = "settings.hiddenVitals"
        static let showSleepCard = "settings.showSleepCard"
        static let appearance = "settings.appearance"
        static let dismissedSuggestions = "settings.dismissedSuggestions"
    }

    private let defaults: UserDefaults

    var weightUnit: WeightUnit {
        didSet { defaults.set(weightUnit.rawValue, forKey: Key.weightUnit) }
    }

    var volumeUnit: VolumeUnit {
        didSet { defaults.set(volumeUnit.rawValue, forKey: Key.volumeUnit) }
    }

    /// Daily water target in millilitres.
    var dailyWaterGoalML: Double {
        didSet { defaults.set(dailyWaterGoalML, forKey: Key.dailyWaterGoalML) }
    }

    var waterRemindersEnabled: Bool {
        didSet { defaults.set(waterRemindersEnabled, forKey: Key.waterRemindersEnabled) }
    }

    var reminderStartHour: Int {
        didSet { defaults.set(reminderStartHour, forKey: Key.reminderStartHour) }
    }

    var reminderEndHour: Int {
        didSet { defaults.set(reminderEndHour, forKey: Key.reminderEndHour) }
    }

    var reminderIntervalMinutes: Int {
        didSet { defaults.set(reminderIntervalMinutes, forKey: Key.reminderIntervalMinutes) }
    }

    /// Vitals hidden from the Health dashboard. Stored as the *hidden* set (not
    /// the visible one) so any metric added in a future update shows up
    /// automatically instead of being invisible to existing installs.
    var hiddenVitals: Set<String> {
        didSet { defaults.set(Array(hiddenVitals), forKey: Key.hiddenVitals) }
    }

    /// Whether the sleep card appears on the Health dashboard.
    var showSleepCard: Bool {
        didSet { defaults.set(showSleepCard, forKey: Key.showSleepCard) }
    }

    /// Light/dark override. `.system` follows the phone's setting.
    var appearance: Appearance {
        didSet { defaults.set(appearance.rawValue, forKey: Key.appearance) }
    }

    /// Recovery suggestions the user swiped away, keyed by routine name.
    /// A dismissal snoozes the suggestion rather than deleting anything.
    var dismissedSuggestions: [String: Date] {
        didSet { defaults.set(dismissedSuggestions, forKey: Key.dismissedSuggestions) }
    }

    /// Snoozes a suggestion. Entries older than a week are pruned on the way.
    func dismissSuggestion(_ routineName: String) {
        let weekAgo = Date.now.addingTimeInterval(-7 * 24 * 3600)
        var updated = dismissedSuggestions.filter { $0.value > weekAgo }
        updated[routineName] = .now
        dismissedSuggestions = updated
    }

    /// `true` while a dismissal is still fresh. Three days matches the
    /// training window that drives suggestions, so a hidden routine stays
    /// hidden for the current cycle and naturally comes back.
    func isSuggestionDismissed(_ routineName: String, days: Int = 3) -> Bool {
        guard let dismissed = dismissedSuggestions[routineName] else { return false }
        let cutoff = Calendar.current.date(byAdding: .day, value: -days, to: .now) ?? .now
        return dismissed > cutoff
    }

    func isVisible(_ kind: VitalKind) -> Bool {
        !hiddenVitals.contains(kind.rawValue)
    }

    func setVisible(_ kind: VitalKind, _ visible: Bool) {
        if visible {
            hiddenVitals.remove(kind.rawValue)
        } else {
            hiddenVitals.insert(kind.rawValue)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        weightUnit = WeightUnit(
            rawValue: defaults.string(forKey: Key.weightUnit) ?? ""
        ) ?? .pounds

        volumeUnit = VolumeUnit(
            rawValue: defaults.string(forKey: Key.volumeUnit) ?? ""
        ) ?? .ounces

        let storedGoal = defaults.double(forKey: Key.dailyWaterGoalML)
        dailyWaterGoalML = storedGoal > 0 ? storedGoal : 3_000

        waterRemindersEnabled = defaults.bool(forKey: Key.waterRemindersEnabled)

        let storedStart = defaults.integer(forKey: Key.reminderStartHour)
        reminderStartHour = storedStart > 0 ? storedStart : 8

        let storedEnd = defaults.integer(forKey: Key.reminderEndHour)
        reminderEndHour = storedEnd > 0 ? storedEnd : 21

        let storedInterval = defaults.integer(forKey: Key.reminderIntervalMinutes)
        reminderIntervalMinutes = storedInterval > 0 ? storedInterval : 90

        hiddenVitals = Set(defaults.stringArray(forKey: Key.hiddenVitals) ?? [])

        // Default true; `bool(forKey:)` alone would default to false.
        showSleepCard = defaults.object(forKey: Key.showSleepCard) == nil
            ? true
            : defaults.bool(forKey: Key.showSleepCard)

        appearance = Appearance(
            rawValue: defaults.string(forKey: Key.appearance) ?? ""
        ) ?? .system

        dismissedSuggestions =
            (defaults.dictionary(forKey: Key.dismissedSuggestions) as? [String: Date]) ?? [:]
    }

    // MARK: - Weight helpers

    /// Converts a stored kilogram value into the user's preferred unit.
    func displayWeight(fromKilograms kilograms: Double) -> Double {
        kilograms / weightUnit.toKilograms
    }

    /// Converts a value the user typed into kilograms for storage.
    func kilograms(fromDisplayWeight value: Double) -> Double {
        value * weightUnit.toKilograms
    }

    /// Coach default weight step: 5 lb or 2.5 kg.
    var defaultWeightStepKg: Double {
        kilograms(fromDisplayWeight: weightUnit == .pounds ? 5 : 2.5)
    }

    /// Step choices offered per exercise, in kg, for the current units.
    var weightStepChoicesKg: [Double] {
        let display: [Double] = weightUnit == .pounds ? [1, 2.5, 5, 10] : [0.5, 1, 1.25, 2.5, 5]
        return display.map { kilograms(fromDisplayWeight: $0) }
    }

    /// Rounds a kg value to 0.1 of the display unit, so coach targets read
    /// 55 lb rather than 54.98.
    func roundedForDisplay(kilograms: Double) -> Double {
        let display = (displayWeight(fromKilograms: kilograms) * 10).rounded() / 10
        return self.kilograms(fromDisplayWeight: display)
    }

    func formattedWeight(fromKilograms kilograms: Double) -> String {
        let value = displayWeight(fromKilograms: kilograms)
        let digits = value.rounded() == value ? 0 : 1
        let number = value.formatted(.number.precision(.fractionLength(digits)))
        return "\(number) \(weightUnit.label)"
    }

    // MARK: - Volume helpers

    func displayVolume(fromMillilitres millilitres: Double) -> Double {
        millilitres / volumeUnit.toMillilitres
    }

    func millilitres(fromDisplayVolume value: Double) -> Double {
        value * volumeUnit.toMillilitres
    }

    func formattedVolume(fromMillilitres millilitres: Double) -> String {
        let value = displayVolume(fromMillilitres: millilitres)
        return "\(value.formatted(.number.precision(.fractionLength(0)))) \(volumeUnit.label)"
    }

    /// The quick-add buttons on the Water tab, in millilitres.
    var quickAddOptions: [Double] {
        switch volumeUnit {
        case .ounces:
            [8, 12, 16, 24, 32].map { $0 * VolumeUnit.ounces.toMillilitres }
        case .millilitres:
            [250, 350, 500, 750, 1_000]
        }
    }
}
