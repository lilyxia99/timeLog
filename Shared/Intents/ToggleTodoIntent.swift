import AppIntents
import SwiftData
import Foundation
import WidgetKit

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
        var descriptor = FetchDescriptor<Memo>(
            predicate: #Predicate { $0.id == uuid }
        )
        descriptor.fetchLimit = 1
        guard let memo = (try? context.fetch(descriptor))?.first else { return .result() }

        memo.setDone(!memo.done)
        try context.save()
        AppGroup.markDataChanged()
        WidgetRefresher.reloadPlanningWidgetsAfterTodoIntent()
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
    static var isDiscoverable: Bool = false

    /// Absolute offset requested by the currently rendered page. Using an
    /// explicit target avoids lost increments when WidgetKit coalesces taps.
    @Parameter(title: "目标位置")
    var targetOffset: Int

    /// How many rows the widget is currently showing.
    @Parameter(title: "每页行数")
    var pageSize: Int

    /// Total todos, so the offset can be clamped without a fetch.
    @Parameter(title: "总数")
    var total: Int

    init() {}

    init(targetOffset: Int, pageSize: Int, total: Int) {
        self.targetOffset = targetOffset
        self.pageSize = pageSize
        self.total = total
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        WidgetPaging.setOffset(
            WidgetPaging.clamped(targetOffset, total: total, pageSize: pageSize)
        )
        WidgetPaging.markPageRequest()
        // Some iOS builds do not request a fresh timeline for an intent used
        // by a StaticConfiguration widget. Refresh only this widget kind; its
        // provider sees the page marker above and serves the cached rows, so
        // this stays cheap and the arrow cannot appear to do nothing.
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.todoWidgetKind)
        // WidgetKit occasionally coalesces the reload requested during the
        // same transaction that changed the shared offset. A short second
        // request lands after the intent result snapshot has settled. The
        // provider takes its cached-row fast path, so this does not reopen the
        // database or rescan calendars.
        try? await Task.sleep(for: .milliseconds(180))
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.todoWidgetKind)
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
        var planDescriptor = FetchDescriptor<PlanEntry>(
            predicate: #Predicate { $0.id == uuid }
        )
        planDescriptor.fetchLimit = 1
        guard let plan = (try? context.fetch(planDescriptor))?.first else { return .result() }

        let day = Date(timeIntervalSince1970: dayTimestamp)
        let dayKey = PlanCompletion.dayKey(for: day)
        let completionDescriptor = FetchDescriptor<PlanCompletion>(
            predicate: #Predicate { $0.planID == uuid && $0.dayKey == dayKey }
        )
        let completions = (try? context.fetch(completionDescriptor)) ?? []
        let isDone = PlanCompletionService.isDone(plan, on: day, completions: completions)
        PlanCompletionService.setDone(!isDone, for: plan, on: day, completions: completions, in: context)
        // `setDone` saves and publishes the shared-data revision itself.
        WidgetRefresher.reloadPlanningWidgetsAfterTodoIntent()
        return .result()
    }
}

/// Ticks an imported calendar event off (or back on) from the todo widget.
/// Notion completion is deliberately pushed after the local save so the
/// widget remains responsive even while the remote service is slow.
struct ToggleSubscribedTodoDoneIntent: AppIntent {
    static var title: LocalizedStringResource = "切换订阅日程完成状态"
    static var openAppWhenRun: Bool = false

    @Parameter(title: "订阅日程 ID") var todoID: String

    init() {}
    init(todoID: String) { self.todoID = todoID }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let uuid = UUID(uuidString: todoID) else { return .result() }
        let context = ModelContext(ModelContainerFactory.makeShared())
        var descriptor = FetchDescriptor<SubscribedTodo>(
            predicate: #Predicate { $0.id == uuid }
        )
        descriptor.fetchLimit = 1
        guard let todo = (try? context.fetch(descriptor))?.first else { return .result() }
        todo.setDone(!todo.done)
        try? context.save()
        AppGroup.markDataChanged()
        WidgetRefresher.reloadPlanningWidgetsAfterTodoIntent()
        NotionCalendarService.pushCompletion(for: todo, in: context)
        return .result()
    }
}
