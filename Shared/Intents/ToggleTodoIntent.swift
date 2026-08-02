import AppIntents
import SwiftData
import Foundation

/// Ticks a plain memo off (or back on) straight from the todo widget.
struct ToggleMemoDoneIntent: AppIntent {
    static var title: LocalizedStringResource = "切换备忘完成状态"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "备忘 ID")
    var memoID: String

    var testContainer: ModelContainer?

    init() {}

    init(memoID: String) {
        self.memoID = memoID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let uuid = UUID(uuidString: memoID) else { return .result() }
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let memos = (try? context.fetch(FetchDescriptor<Memo>())) ?? []
        guard let memo = memos.first(where: { $0.id == uuid }) else { return .result() }

        memo.setDone(!memo.done)
        try context.save()
        AppGroup.markDataChanged()
        WidgetRefresher.refreshWidgetsOnly(context: context)
        return .result()
    }
}

/// Steps the todo widget's visible window by one page.
///
/// Widgets cannot scroll — they are static snapshots — so paging through with
/// buttons is how every todo becomes reachable without opening the app.
struct ScrollTodoWidgetIntent: AppIntent {
    static var title: LocalizedStringResource = "翻动待办小组件"
    static var openAppWhenRun: Bool = false

    /// +1 scrolls down, -1 scrolls up.
    @Parameter(title: "方向")
    var direction: Int

    /// How many rows the widget is currently showing.
    @Parameter(title: "每页行数")
    var pageSize: Int

    /// Total todos, so the offset can be clamped without a fetch.
    @Parameter(title: "总数")
    var total: Int

    init() {}

    init(direction: Int, pageSize: Int, total: Int) {
        self.direction = direction
        self.pageSize = pageSize
        self.total = total
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetPaging.advance(direction: direction, total: total, pageSize: pageSize)
        WidgetRefresher.reloadWidgetTimelines()
        return .result()
    }
}

/// Ticks a plan occurrence off (or back on) from the todo widget. The day is
/// carried explicitly so a recurring plan toggles only that occurrence.
struct TogglePlanDoneIntent: AppIntent {
    static var title: LocalizedStringResource = "切换待办完成状态"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "待办 ID")
    var planID: String

    /// Occurrence day as seconds since 1970, so recurring plans stay per-day.
    @Parameter(title: "日期")
    var dayTimestamp: Double

    var testContainer: ModelContainer?

    init() {}

    init(planID: String, dayTimestamp: Double) {
        self.planID = planID
        self.dayTimestamp = dayTimestamp
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let uuid = UUID(uuidString: planID) else { return .result() }
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let plans = (try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []
        guard let plan = plans.first(where: { $0.id == uuid }) else { return .result() }

        let day = Date(timeIntervalSince1970: dayTimestamp)
        let completions = (try? context.fetch(FetchDescriptor<PlanCompletion>())) ?? []
        let isDone = PlanCompletionService.isDone(plan, on: day, completions: completions)
        PlanCompletionService.setDone(!isDone, for: plan, on: day, completions: completions, in: context)
        AppGroup.markDataChanged()
        WidgetRefresher.refreshWidgetsOnly(context: context)
        return .result()
    }
}
