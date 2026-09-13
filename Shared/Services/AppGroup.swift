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

    /// Widget extensions are separate processes. App-group UserDefaults can
    /// lag briefly across that boundary, which is long enough for a requested
    /// timeline reload to reuse an old goal-history cache. The small file is
    /// the immediate cross-process source of truth; UserDefaults remains for
    /// existing installs and SwiftUI's AppStorage observers.
    private static var dataRevisionFileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: id)?
            .appendingPathComponent("shared-data-revision.txt", isDirectory: false)
    }

    static var dataRevision: Int {
        if let url = dataRevisionFileURL,
           let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .utf8),
           let revision = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return max(0, revision)
        }
        return UserDefaults(suiteName: id)?.integer(forKey: dataRevisionKey) ?? 0
    }

    /// Lets the main app rebuild its queries after an App Intent writes to the
    /// shared SwiftData store from the widget process.
    static func markDataChanged() {
        WidgetPaging.clearPageRequest()
        guard let defaults = UserDefaults(suiteName: id) else { return }
        let nextRevision = max(defaults.integer(forKey: dataRevisionKey), dataRevision) + 1
        defaults.set(nextRevision, forKey: dataRevisionKey)
        guard let url = dataRevisionFileURL,
              let data = String(nextRevision).data(using: .utf8)
        else { return }
        try? data.write(to: url, options: .atomic)
    }
}
