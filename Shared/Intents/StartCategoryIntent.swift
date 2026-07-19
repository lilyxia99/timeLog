import AppIntents
import SwiftData
import Foundation

struct StartCategoryIntent: AppIntent {
    static var title: LocalizedStringResource = "开始记录分类"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "分类ID")
    var categoryId: String

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        guard let uuid = UUID(uuidString: categoryId) else { return .result() }
        let descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == uuid })
        guard let category = (try? context.fetch(descriptor))?.first else { return .result() }

        TrackingService.start(category: category, in: context)
        WidgetRefresher.refreshAll(context: context)
        return .result()
    }
}
