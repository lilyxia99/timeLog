import AppIntents
import Foundation
import SwiftData

/// Starts a todo's category timer, creates the actual time block, and links
/// it back to the selected repeating/irregular todo in one Shortcuts action.
struct StartPlanTodoIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "开始待办计时"
    static var description = IntentDescription("开始重复或不定期待办的分类计时，并关联时间块和备注。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "待办")
    var todo: PlanTodoEntity

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let now = Date.now
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let id = todo.id
        let descriptor = FetchDescriptor<PlanEntry>(predicate: #Predicate { $0.id == id })

        guard let plan = (try? context.fetch(descriptor))?.first else {
            return .result(dialog: "找不到这个待办了。")
        }
        guard PlanCompletionService.isRecurring(plan) else {
            return .result(dialog: "这个待办不是重复或不定期待办。")
        }
        guard let category = plan.category else {
            return .result(dialog: "请先为这个待办选择分类。")
        }

        let entry = TrackingService.start(
            category: category,
            in: context,
            now: now,
            onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
        )
        // This both records the relationship and appends the todo text to the
        // actual block's note without duplicating an existing line.
        PlanLinking.link(entry: entry, to: plan, in: context)
        AppGroup.markDataChanged()
        await WidgetRefresher.refreshAllAwaitingActivityUpdate(
            context: context,
            now: now,
            forceGoalReminders: true
        )
        return .result(dialog: "已开始记录 \(todo.todo)。")
    }
}
