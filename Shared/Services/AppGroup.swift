import Foundation

enum AppGroup {
    static let id = "group.com.homarr.timelog"
    static let homeWidgetKind = "TimeLogHomeWidget"
    static let lockScreenWidgetKind = "TimeLogLockScreenWidget"
    static let waterfallWidgetKind = "TimeLogWaterfallWidget"
    static let todoWidgetKind = "TimeLogTodoWidget"
    static let goalWidgetKind = "TimeLogHabitGoalWidget"
    static let medalWidgetKind = "TimeLogMedalWidget"
    static let dataRevisionKey = "sharedDataRevision"

    static var dataRevision: Int {
        UserDefaults(suiteName: id)?.integer(forKey: dataRevisionKey) ?? 0
    }

    /// Lets the main app rebuild its queries after an App Intent writes to the
    /// shared SwiftData store from the widget process.
    static func markDataChanged() {
        guard let defaults = UserDefaults(suiteName: id) else { return }
        defaults.set(defaults.integer(forKey: dataRevisionKey) + 1, forKey: dataRevisionKey)
    }
}
