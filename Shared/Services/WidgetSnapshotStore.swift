import Foundation

struct WidgetCategorySnapshot: Codable, Equatable, Identifiable {
    let id: UUID
    let name: String
    let colorHex: String
}

struct WidgetSnapshot: Codable, Equatable {
    let categories: [WidgetCategorySnapshot]
    let runningCategoryID: UUID?
    let runningCategoryName: String?
    let runningCategoryColorHex: String?
    let runningStartTs: Date?
    let savedAt: Date
    var isOptimistic: Bool = false
}

enum WidgetSnapshotStore {
    static let snapshotKey = "widgetStateSnapshotV1"

    private static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.id) ?? .standard
    }

    static func load(defaults: UserDefaults? = nil) -> WidgetSnapshot? {
        let store = defaults ?? sharedDefaults
        guard let data = store.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func save(_ snapshot: WidgetSnapshot, defaults: UserDefaults? = nil) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        (defaults ?? sharedDefaults).set(data, forKey: snapshotKey)
    }

    static func preferredSnapshot(
        cached: WidgetSnapshot?,
        database: WidgetSnapshot,
        now: Date,
        optimisticLifetime: TimeInterval = 10
    ) -> WidgetSnapshot {
        guard let cached,
              cached.isOptimistic,
              now.timeIntervalSince(cached.savedAt) >= 0,
              now.timeIntervalSince(cached.savedAt) <= optimisticLifetime
        else { return database }
        return cached
    }
}
