import AppIntents
import SwiftData
import Foundation

struct StartCategoryIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "开始记录分类"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "分类")
    var category: CategoryEntity

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let now = Date.now
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let uuid = category.id
        let descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == uuid })
        guard let cat = (try? context.fetch(descriptor))?.first else { return .result() }

        TrackingService.start(
            category: cat,
            in: context,
            now: now,
            onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
        )
        // Await ActivityKit before asking WidgetKit for a reload. This intent
        // can run while the app is closed and the background execution window
        // should be spent creating the Live Activity first.
        await WidgetRefresher.refreshAllAwaitingActivityUpdate(
            context: context,
            now: now,
            forceGoalReminders: true
        )
        // A Home Screen widget still executes this as a LiveActivityIntent.
        // iOS briefly applies its interactive-island transition; on some
        // versions the compact leading label can remain at the transition's
        // shifted position. Re-publishing the same state after that transition
        // settles restores the normal layout without changing the timer.
        guard LiveActivityPreferences.liveActivityEnabled() else { return .result() }
        try? await Task.sleep(for: .milliseconds(420))
        await WidgetRefresher.updateActivity(context: context, now: .now)
        return .result()
    }
}
