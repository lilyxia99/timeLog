import AppIntents
import WidgetKit

struct ToggleWidgetPageIntent: AppIntent {
    static var title: LocalizedStringResource = "切换小组件分类页"
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        WidgetStylePreferences.advancePage()
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.homeWidgetKind)
        return .result()
    }
}
