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
        await Self.stop(in: testContainer ?? ModelContainerFactory.makeShared())
        return .result()
    }

    @MainActor
    static func stop(in container: ModelContainer, expectedID: UUID? = nil) async {
        let now = Date.now
        let context = ModelContext(container)
        if let expectedID, TrackingService.runningEntry(in: context)?.id != expectedID {
            return
        }
        // TrackingService publishes the revision. Refresh once with the saved state.
        let didStop = TrackingService.stop(in: context, now: now)
        await WidgetRefresher.refreshAllAwaitingActivityUpdate(
            context: context,
            now: now,
            forceGoalReminders: true
        )
        if didStop {
            WidgetRefresher.reloadGoalAndMedalWidgets()
        }
    }
}

struct StopDisplayedTimerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "停止当前显示的计时"
    static var isDiscoverable: Bool = false
    static var openAppWhenRun: Bool = false
    @Parameter(title: "记录 ID") var entryID: String

    init() {}
    init(entryID: UUID) { self.entryID = entryID.uuidString }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let target = UUID(uuidString: entryID) else { return .result() }
        await StopTrackingIntent.stop(in: ModelContainerFactory.makeShared(), expectedID: target)
        return .result()
    }
}
