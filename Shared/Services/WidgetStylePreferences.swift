import Foundation

enum WidgetButtonSize: String, CaseIterable, Identifiable {
    case small
    case medium
    case large

    var id: String { rawValue }

    var title: String {
        switch self {
        case .small: return "小"
        case .medium: return "中"
        case .large: return "大"
        }
    }
}

enum TodoWidgetTitleStyle: String, CaseIterable, Identifiable {
    case wrap
    case truncate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .wrap: return "自动换行"
        case .truncate: return "末尾 … 省略"
        }
    }
}

struct WidgetCategoryLayout: Equatable {
    let orderedVisibleIDs: [UUID]
    let pageIDs: [UUID]
    let pageCount: Int
    let currentPage: Int
    let buttonSize: WidgetButtonSize
}

enum WidgetStylePreferences {
    static let maximumLockScreenCategoryCount = 12
    static let hiddenCategoryIDsKey = "widgetHiddenCategoryIDs"
    static let categoryOrderKey = "widgetCategoryOrder"
    static let pageCountKey = "widgetCategoryPageCount"
    static let currentPageKey = "widgetCategoryCurrentPage"
    static let buttonSizeKey = "widgetCategoryButtonSize"
    static let todoTitleStyleKey = "todoWidgetTitleStyle"
    static let lockScreenFollowsHomeKey = "lockScreenFollowsHomeWidget"
    static let lockScreenCategoryIDsKey = "lockScreenCategoryIDs"

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.id) ?? .standard
    }

    static func hiddenCategoryIDs(defaults: UserDefaults? = nil) -> Set<UUID> {
        let store = defaults ?? sharedDefaults
        let values = store.stringArray(forKey: hiddenCategoryIDsKey) ?? []
        return Set(values.compactMap(UUID.init(uuidString:)))
    }

    static func orderedCategoryIDs(defaults: UserDefaults? = nil) -> [UUID] {
        let store = defaults ?? sharedDefaults
        return (store.stringArray(forKey: categoryOrderKey) ?? [])
            .compactMap(UUID.init(uuidString:))
    }

    static func pageCount(defaults: UserDefaults? = nil) -> Int {
        let store = defaults ?? sharedDefaults
        guard store.object(forKey: pageCountKey) != nil else { return 1 }
        return min(max(store.integer(forKey: pageCountKey), 1), 2)
    }

    static func currentPage(defaults: UserDefaults? = nil) -> Int {
        max((defaults ?? sharedDefaults).integer(forKey: currentPageKey), 0)
    }

    static func buttonSize(defaults: UserDefaults? = nil) -> WidgetButtonSize {
        let store = defaults ?? sharedDefaults
        guard let raw = store.string(forKey: buttonSizeKey),
              let size = WidgetButtonSize(rawValue: raw) else {
            return .medium
        }
        return size
    }

    static func todoTitleStyle(defaults: UserDefaults? = nil) -> TodoWidgetTitleStyle {
        let store = defaults ?? sharedDefaults
        guard let raw = store.string(forKey: todoTitleStyleKey),
              let style = TodoWidgetTitleStyle(rawValue: raw) else {
            return .wrap
        }
        return style
    }

    static func layout(allCategoryIDs: [UUID], defaults: UserDefaults? = nil) -> WidgetCategoryLayout {
        let store = defaults ?? sharedDefaults
        let allIDs = Set(allCategoryIDs)
        let hidden = hiddenCategoryIDs(defaults: store)
        let savedOrder = orderedCategoryIDs(defaults: store)

        var ordered = savedOrder.filter { allIDs.contains($0) && !hidden.contains($0) }
        let alreadyOrdered = Set(ordered)
        ordered.append(contentsOf: allCategoryIDs.filter { !hidden.contains($0) && !alreadyOrdered.contains($0) })

        let requestedPageCount = pageCount(defaults: store)
        let effectivePageCount = ordered.isEmpty ? 1 : min(requestedPageCount, ordered.count)
        let selectedPage = min(currentPage(defaults: store), effectivePageCount - 1)
        let pageSize = ordered.isEmpty ? 0 : Int(ceil(Double(ordered.count) / Double(effectivePageCount)))
        let start = selectedPage * pageSize
        let end = min(start + pageSize, ordered.count)
        let pageIDs = start < end ? Array(ordered[start..<end]) : []

        return WidgetCategoryLayout(
            orderedVisibleIDs: ordered,
            pageIDs: pageIDs,
            pageCount: effectivePageCount,
            currentPage: selectedPage,
            buttonSize: buttonSize(defaults: store)
        )
    }

    static func setHiddenCategoryIDs(_ ids: Set<UUID>, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(ids.map(\.uuidString).sorted(), forKey: hiddenCategoryIDsKey)
    }

    static func setOrderedCategoryIDs(_ ids: [UUID], defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(ids.map(\.uuidString), forKey: categoryOrderKey)
    }

    static func setPageCount(_ count: Int, defaults: UserDefaults? = nil) {
        let store = defaults ?? sharedDefaults
        store.set(min(max(count, 1), 2), forKey: pageCountKey)
        if count <= 1 {
            store.set(0, forKey: currentPageKey)
        }
    }

    static func setButtonSize(_ size: WidgetButtonSize, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(size.rawValue, forKey: buttonSizeKey)
    }

    static func setTodoTitleStyle(_ style: TodoWidgetTitleStyle, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(style.rawValue, forKey: todoTitleStyleKey)
    }

    // MARK: - Lock screen widget categories

    static func lockScreenFollowsHome(defaults: UserDefaults? = nil) -> Bool {
        let store = defaults ?? sharedDefaults
        guard store.object(forKey: lockScreenFollowsHomeKey) != nil else { return true }
        return store.bool(forKey: lockScreenFollowsHomeKey)
    }

    static func setLockScreenFollowsHome(_ follows: Bool, defaults: UserDefaults? = nil) {
        (defaults ?? sharedDefaults).set(follows, forKey: lockScreenFollowsHomeKey)
    }

    static func lockScreenCategoryIDs(defaults: UserDefaults? = nil) -> [UUID] {
        Array(
            ((defaults ?? sharedDefaults).stringArray(forKey: lockScreenCategoryIDsKey) ?? [])
                .compactMap(UUID.init(uuidString:))
                .reduce(into: [UUID]()) { ids, id in
                    if !ids.contains(id) { ids.append(id) }
                }
                .prefix(maximumLockScreenCategoryCount)
        )
    }

    static func setLockScreenCategoryIDs(_ ids: [UUID], defaults: UserDefaults? = nil) {
        let limited = Array(
            ids.reduce(into: [UUID]()) { unique, id in
                if !unique.contains(id) { unique.append(id) }
            }
            .prefix(maximumLockScreenCategoryCount)
        )
        (defaults ?? sharedDefaults).set(limited.map(\.uuidString), forKey: lockScreenCategoryIDsKey)
    }

    /// IDs to show on the lock screen widget, in order. Follows the home
    /// widget's visible ordering unless a custom selection is active; a custom
    /// selection that no longer matches any existing category falls back to
    /// the home ordering.
    static func lockScreenIDs(allCategoryIDs: [UUID], defaults: UserDefaults? = nil) -> [UUID] {
        let store = defaults ?? sharedDefaults
        let homeOrdered = layout(allCategoryIDs: allCategoryIDs, defaults: store).orderedVisibleIDs
        guard !lockScreenFollowsHome(defaults: store) else {
            return Array(homeOrdered.prefix(maximumLockScreenCategoryCount))
        }
        let all = Set(allCategoryIDs)
        let custom = lockScreenCategoryIDs(defaults: store).filter(all.contains)
        return custom.isEmpty
            ? Array(homeOrdered.prefix(maximumLockScreenCategoryCount))
            : Array(custom.prefix(maximumLockScreenCategoryCount))
    }

    static func advancePage(defaults: UserDefaults? = nil) {
        let store = defaults ?? sharedDefaults
        let count = pageCount(defaults: store)
        guard count > 1 else {
            store.set(0, forKey: currentPageKey)
            return
        }
        store.set((currentPage(defaults: store) + 1) % count, forKey: currentPageKey)
    }
}
