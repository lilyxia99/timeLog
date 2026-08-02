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
    }
}
