import SwiftData
import SwiftUI

@main
struct VitalsWatchApp: App {
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(settings)
        }
        .modelContainer(WatchModelContainer.shared)
    }
}

/// Horizontal page navigation between the four areas; replaced by the
/// workout's own pages while a workout runs.
struct WatchRootView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        Group {
            // Mid-workout the other areas step aside: one swipe layer only.
            if WatchWorkoutManager.shared.isRunning {
                ActiveWorkoutPages()
            } else {
                TabView {
                    WatchWorkoutView()
                    WatchVitalsView()
                    WatchRecoveryView()
                    WatchWaterView()
                }
                .tabViewStyle(.page)
            }
        }
        .task {
            #if DEBUG
            if let mode = WatchScreenshot.mode {
                WatchWorkoutManager.shared.startPreview(template: WatchScreenshot.template)
                if mode == "finish" { WatchWorkoutManager.shared.finishPromptShown = true }
                return
            }
            #endif
            WatchSyncService.shared.activate(settings: settings)
            await WatchWorkoutManager.shared.requestAuthorization()
            try? await HealthKitService.shared.requestAuthorization()
        }
    }
}

#if DEBUG
/// Debug-only: launch with `-vitalsScreenshot workout|metrics|finish` for
/// simulator layout checks (sample workout, no HealthKit, no sync).
enum WatchScreenshot {
    static var mode: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-vitalsScreenshot"), index + 1 < args.count else { return nil }
        return args[index + 1]
    }

    static let template: SyncTemplate = {
        let lb = 0.453_592_37
        func sets(_ values: [(Double, Int)]) -> [SyncPlanSet] {
            values.enumerated().map { SyncPlanSet(setNumber: $0.offset + 1, reps: $0.element.1, weightKg: $0.element.0 * lb) }
        }
        return SyncTemplate(name: "Push Day", sortOrder: 0, items: [
            SyncTemplateItem(exerciseName: "Incline Dumbbell Press", muscleGroupRaw: "chest", restSeconds: 90,
                             sets: sets([(50, 10), (50, 9), (50, 8)]), repCountingModeRaw: "wrist",
                             repRangeLow: 8, repRangeHigh: 12, weightStepKg: 5 * lb),
            SyncTemplateItem(exerciseName: "Lat Pulldown", muscleGroupRaw: "back", restSeconds: 90,
                             sets: sets([(120, 12), (120, 11), (120, 10)]), repCountingModeRaw: "stack",
                             repRangeLow: 8, repRangeHigh: 12, weightStepKg: 5 * lb),
            SyncTemplateItem(exerciseName: "Cable Fly", muscleGroupRaw: "chest", restSeconds: 60,
                             sets: sets([(30, 12), (30, 12)])),
        ])
    }()
}
#endif
