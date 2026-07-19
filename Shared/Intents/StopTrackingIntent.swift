import AppIntents
import SwiftData
import Foundation

struct StopTrackingIntent: AppIntent {
    static var title: LocalizedStringResource = "停止记录"
    static var openAppWhenRun: Bool = false

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        TrackingService.stop(in: context)
        WidgetRefresher.refreshAll(context: context)
        return .result()
    }
}
