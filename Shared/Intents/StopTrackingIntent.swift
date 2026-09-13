import AppIntents
import SwiftData
import Foundation

struct StopTrackingIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "停止记录"
    static var openAppWhenRun: Bool = false

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let now = Date.now
        WidgetRefresher.publishOptimisticStop(now: now)

        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let didStop = TrackingService.stop(in: context, now: now)
        AppGroup.markDataChanged()
        await WidgetRefresher.refreshAllAwaitingActivityUpdate(
            context: context,
            now: now,
            forceGoalReminders: true
        )
        if didStop {
            WidgetRefresher.reloadGoalAndMedalWidgets()
        }
        return .result()
    }
}
