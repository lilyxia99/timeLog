import AppIntents
import WidgetKit

/// Lets Shortcuts explicitly request a fresh "Plan & Changes" widget entry.
/// The large widget provider uses the new entry's date as the red time ruler,
/// so this refreshes both the plan display and its current-time indicator.
struct RefreshPlanAndChangesWidgetIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新计划与变化"
    static var description = IntentDescription("立即请求刷新 TimeLog 的计划与变化组件及当前时间指示线。")
    static var openAppWhenRun: Bool = false

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        WidgetRefresher.reloadPlanAndChangesWidget()
        return .result(dialog: "已请求刷新计划与变化组件及时间指示线。")
    }
}

/// A direct Shortcuts action for users who want the notes waterfall to redraw
/// immediately, without waiting for the normal widget timeline refresh.
struct RefreshWaterfallWidgetIntent: AppIntent {
    static var title: LocalizedStringResource = "刷新备注瀑布流小组件"
    static var description = IntentDescription("立即刷新 TimeLog 的桌面备注瀑布流小组件。")
    static var openAppWhenRun: Bool = false

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        WidgetRefresher.reloadWaterfallWidget()
        return .result(dialog: "已请求刷新备注瀑布流小组件。")
    }
}

private enum TodoWidgetShortcutPaging {
    static func move(direction: Int) async {
        WidgetPaging.advanceShortcutPage(direction: direction)
        WidgetPaging.markPageRequest()
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.todoWidgetKind)

        // A second lightweight request addresses WidgetKit occasionally
        // coalescing the reload that immediately follows an App Intent.
        try? await Task.sleep(for: .milliseconds(180))
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.todoWidgetKind)
    }
}

struct TodoWidgetPreviousPageIntent: AppIntent {
    static var title: LocalizedStringResource = "待办小组件上一页"
    static var description = IntentDescription("将桌面待办小组件向上翻一页。")
    static var openAppWhenRun: Bool = false

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await TodoWidgetShortcutPaging.move(direction: -1)
        return .result(dialog: "待办小组件已上翻一页。")
    }
}

struct TodoWidgetNextPageIntent: AppIntent {
    static var title: LocalizedStringResource = "待办小组件下一页"
    static var description = IntentDescription("将桌面待办小组件向下翻一页。")
    static var openAppWhenRun: Bool = false

    init() {}

    func perform() async throws -> some IntentResult & ProvidesDialog {
        await TodoWidgetShortcutPaging.move(direction: 1)
        return .result(dialog: "待办小组件已下翻一页。")
    }
}
