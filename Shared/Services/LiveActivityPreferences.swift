import Foundation

/// User-facing switches for the Live Activity (lock screen) and its Dynamic
/// Island presentation. Both default to ON; stored in the App Group so the
/// widget extension can read the same values the main app writes.
enum LiveActivityPreferences {
    static let liveActivityEnabledKey = "liveActivityEnabled"
    static let dynamicIslandEnabledKey = "dynamicIslandEnabled"

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.id) ?? .standard
    }

    /// Master switch. When off, no Live Activity is created (neither lock
    /// screen nor Dynamic Island).
    static func liveActivityEnabled(defaults: UserDefaults? = nil) -> Bool {
        let store = defaults ?? sharedDefaults
        guard store.object(forKey: liveActivityEnabledKey) != nil else { return true }
        return store.bool(forKey: liveActivityEnabledKey)
    }

    static func setLiveActivityEnabled(_ enabled: Bool, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(enabled, forKey: liveActivityEnabledKey)
    }

    /// When off, the Live Activity still runs on the lock screen but the
    /// Dynamic Island presentation is suppressed.
    static func dynamicIslandEnabled(defaults: UserDefaults? = nil) -> Bool {
        let store = defaults ?? sharedDefaults
        guard store.object(forKey: dynamicIslandEnabledKey) != nil else { return true }
        return store.bool(forKey: dynamicIslandEnabledKey)
    }

    static func setDynamicIslandEnabled(_ enabled: Bool, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(enabled, forKey: dynamicIslandEnabledKey)
    }
}
