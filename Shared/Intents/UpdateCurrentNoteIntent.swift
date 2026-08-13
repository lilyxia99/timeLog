import AppIntents
import SwiftData
import Foundation

struct UpdateCurrentNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "修改当前记录备注"
    static var description = IntentDescription("修改正在记录的时间块备注；没有正在记录时修改最近一条记录。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "备注")
    var note: String

    @Parameter(title: "追加到原备注", default: false)
    var appendToExisting: Bool

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let entry = TrackingService.runningEntry(in: context)
            ?? TrackingService.latestClosedEntry(in: context)

        guard let entry else {
            return .result(dialog: "还没有可以修改备注的时间记录。")
        }

        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if appendToExisting, !entry.notes.isEmpty, !trimmed.isEmpty {
            entry.notes += "\n\(trimmed)"
        } else {
            entry.notes = trimmed
        }
        try context.save()
        AppGroup.markDataChanged()
        return .result(dialog: "已经更新当前时间记录的备注。")
    }
}

/// Returns the name of the category that is actively being timed. The explicit
/// "未在记录" value makes the result useful in Shortcuts text/notification
/// actions even when the timer is stopped.
struct CurrentCategoryNameIntent: AppIntent {
    static var title: LocalizedStringResource = "读取当前分类"
    static var description = IntentDescription("返回 TimeLog 当前正在记录的分类名称。")
    static var openAppWhenRun: Bool = false

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let name = TrackingService.runningEntry(in: context)?.category?.name ?? "未在记录"
        return .result(value: name)
    }
}

/// Lets a Shortcut's If action branch on the actual, currently running
/// category. `CategoryEntity` gives Shortcuts a live picker of the user's own
/// categories instead of making them type a fragile category name.
struct IsCurrentCategoryIntent: AppIntent {
    static var title: LocalizedStringResource = "当前是否为分类"
    static var description = IntentDescription("选择一个分类，返回当前是否正在记录该分类。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "分类")
    var category: CategoryEntity

    var testContainer: ModelContainer?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let container = testContainer ?? ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let isCurrent = TrackingService.runningEntry(in: context)?.category?.id == category.id
        return .result(value: isCurrent)
    }
}

struct TimeLogShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: UpdateCurrentNoteIntent(),
            phrases: [
                "用 \(.applicationName) 修改备注",
                "在 \(.applicationName) 更新当前记录备注"
            ],
            shortTitle: "修改记录备注",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: UpdateDailySummaryIntent(),
            phrases: [
                "用 \(.applicationName) 写今日总结",
                "在 \(.applicationName) 修改今天的总结"
            ],
            shortTitle: "修改今日总结",
            systemImageName: "sun.and.horizon"
        )
        AppShortcut(
            intent: ReadDailySummaryIntent(),
            phrases: [
                "读取 \(.applicationName) 今日总结"
            ],
            shortTitle: "读取今日总结",
            systemImageName: "text.book.closed"
        )
        AppShortcut(
            intent: CurrentCategoryNameIntent(),
            phrases: [
                "读取 \(.applicationName) 当前分类",
                "获取 \(.applicationName) 正在记录的分类"
            ],
            shortTitle: "读取当前分类",
            systemImageName: "tag"
        )
        AppShortcut(
            intent: IsCurrentCategoryIntent(),
            phrases: [
                "检查 \(.applicationName) 当前分类"
            ],
            shortTitle: "当前是否为分类",
            systemImageName: "checkmark.circle"
        )
    }
}
