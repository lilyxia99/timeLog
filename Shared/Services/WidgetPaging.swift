import Foundation

/// Page-at-a-time windowing for list widgets.
///
/// WidgetKit renders a static snapshot — there is no scrolling inside a widget,
/// only buttons that re-render it. So "scroll through everything" is done by
/// stepping a window with ▲ / ▼ buttons, the same trick the home widget already
/// uses for its category pages.
enum WidgetPaging {
    static let todoOffsetKey = "todoWidgetOffset"
    private static let todoTotalKey = "todoWidgetLastTotal"
    private static let pageRequestFileName = "todo-widget-page-request.txt"

    /// The App Intent and TimelineProvider frequently run in different
    /// processes. CFPreferences propagation between those processes is not
    /// guaranteed to finish before `reloadTimelines` asks for the next entry,
    /// which made a successful arrow tap render the old page again. A tiny
    /// file in the shared container is immediately visible to both processes;
    /// UserDefaults remains as a migration/fallback path.
    private static var sharedOffsetFileURL: URL? {
        sharedContainerURL?
            .appendingPathComponent("todo-widget-offset.txt", isDirectory: false)
    }

    private static var sharedContainerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)
    }

    private static var pageRequestFileURL: URL? {
        sharedContainerURL?.appendingPathComponent(pageRequestFileName, isDirectory: false)
    }

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.id) ?? .standard
    }

    static func offset(defaults: UserDefaults? = nil) -> Int {
        if let defaults {
            return max(0, defaults.integer(forKey: todoOffsetKey))
        }
        if let url = sharedOffsetFileURL,
           let data = try? Data(contentsOf: url),
           let text = String(data: data, encoding: .utf8),
           let stored = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return max(0, stored)
        }
        return max(0, sharedDefaults.integer(forKey: todoOffsetKey))
    }

    static func setOffset(_ value: Int, defaults: UserDefaults? = nil) {
        let stored = max(0, value)
        if let defaults {
            defaults.set(stored, forKey: todoOffsetKey)
            return
        }

        // Keep the old key up to date for older builds and as a fallback if
        // the app-group container is temporarily unavailable.
        sharedDefaults.set(stored, forKey: todoOffsetKey)
        guard let url = sharedOffsetFileURL,
              let data = String(stored).data(using: .utf8)
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Marks a reload as navigation-only. The timeline provider can then reuse
    /// its already-rendered rows rather than reopening SwiftData and sorting
    /// every plan, memo, and subscribed calendar item for a page change.
    static func markPageRequest(now: Date = .now) {
        guard let url = pageRequestFileURL,
              let data = String(now.timeIntervalSince1970).data(using: .utf8)
        else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func isRecentPageRequest(now: Date = .now, maximumAge: TimeInterval = 30) -> Bool {
        guard let url = pageRequestFileURL,
              let data = try? Data(contentsOf: url),
              let text = String(data: data, encoding: .utf8),
              let timestamp = TimeInterval(text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return false }
        let age = now.timeIntervalSince1970 - timestamp
        return age >= 0 && age <= maximumAge
    }

    /// Any todo mutation invalidates the navigation-only fast path. Regular
    /// timeline refreshes will rebuild and replace the cached rows.
    static func clearPageRequest() {
        guard let url = pageRequestFileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Largest valid first-row index: never scrolls past a full last page, so
    /// the final screen stays full rather than trailing off into blank rows.
    static func maxOffset(total: Int, pageSize: Int) -> Int {
        guard pageSize > 0 else { return 0 }
        return max(0, total - pageSize)
    }

    /// Clamps a requested offset into range.
    static func clamped(_ offset: Int, total: Int, pageSize: Int) -> Int {
        min(max(0, offset), maxOffset(total: total, pageSize: pageSize))
    }

    /// The window of items to draw, plus whether more exist on either side.
    static func page<T>(
        _ items: [T],
        offset: Int,
        pageSize: Int
    ) -> (rows: [T], offset: Int, hasPrevious: Bool, hasNext: Bool) {
        guard pageSize > 0, !items.isEmpty else {
            return ([], 0, false, false)
        }
        let start = clamped(offset, total: items.count, pageSize: pageSize)
        let end = min(start + pageSize, items.count)
        return (
            Array(items[start..<end]),
            start,
            start > 0,
            end < items.count
        )
    }

    /// Steps the stored offset by one page. `direction` is +1 (down) or -1 (up).
    static func advance(
        direction: Int,
        total: Int,
        pageSize: Int,
        defaults: UserDefaults? = nil
    ) {
        let next = offset(defaults: defaults) + direction * max(1, pageSize)
        setOffset(clamped(next, total: total, pageSize: pageSize), defaults: defaults)
    }

    /// The provider records the current count when it builds the visible
    /// widget. This lets a no-parameter Shortcut move one normal page without
    /// exposing implementation details such as total rows or target offsets.
    static func rememberTodoTotal(_ total: Int, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(max(0, total), forKey: todoTotalKey)
    }

    static func advanceShortcutPage(direction: Int, defaults: UserDefaults? = nil) {
        let store = defaults ?? sharedDefaults
        let total = max(0, store.integer(forKey: todoTotalKey))
        // Three is the standard wrapped-title page size in the medium widget.
        // The rendered widget still clamps its own page for every family.
        advance(direction: direction, total: total, pageSize: 3, defaults: store)
    }
}
