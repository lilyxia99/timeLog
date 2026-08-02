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

        TrackingService.start(category: cat, in: context, now: now)
        AppGroup.markDataChanged()
        // Await ActivityKit before asking WidgetKit for a reload. This intent
        // can run while the app is closed and the background execution window
        // should be spent creating the Live Activity first.
        await WidgetRefresher.refreshAllAwaitingActivityUpdate(context: context, now: now)
        return .result()
    }
}
