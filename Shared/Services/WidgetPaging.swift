import Foundation

/// Page-at-a-time windowing for list widgets.
///
/// WidgetKit renders a static snapshot — there is no scrolling inside a widget,
/// only buttons that re-render it. So "scroll through everything" is done by
/// stepping a window with ▲ / ▼ buttons, the same trick the home widget already
/// uses for its category pages.
enum WidgetPaging {
    static let todoOffsetKey = "todoWidgetOffset"

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.id) ?? .standard
    }

    static func offset(defaults: UserDefaults? = nil) -> Int {
        max(0, (defaults ?? sharedDefaults).integer(forKey: todoOffsetKey))
    }

    static func setOffset(_ value: Int, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(max(0, value), forKey: todoOffsetKey)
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
}
