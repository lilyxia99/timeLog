import AppIntents
import WidgetKit

/// Per-widget configuration surfaced in the system's "Edit Widget" sheet.
///
/// iOS exposes no API for enumerating the user's Shortcuts, so this cannot be a
/// true picker — a name field is the closest thing available. It still beats a
/// setting buried in the app: it lives in the native editor, and each placed
/// widget can point at a different shortcut.
struct NoteButtonConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "备注按钮"
    static var description = IntentDescription(
        "✎ 按钮要运行的快捷指令名称。留空则打开 App 并定位到当前记录的备注框。"
    )

    @Parameter(
        title: "快捷指令名称",
        description: "在「快捷指令」App 里新建：请求输入 → 修改当前记录备注。填它的名字。"
    )
    var shortcutName: String?

    init() {}

    init(shortcutName: String?) {
        self.shortcutName = shortcutName
    }

    /// The configured name, falling back to the app-wide setting so widgets
    /// placed before this existed keep working.
    var effectiveShortcutName: String {
        let configured = (shortcutName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return configured.isEmpty ? NoteShortcut.configuredName() : configured
    }
}
