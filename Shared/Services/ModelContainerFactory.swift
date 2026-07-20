import SwiftData
import Foundation

enum ModelContainerFactory {
    static func makeShared() -> ModelContainer {
        let schema = Schema([Category.self, TimeEntry.self, PlanEntry.self, Memo.self])
        guard let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id) else {
            fatalError("App Group container unavailable — check entitlements for \(AppGroup.id)")
        }
        let storeURL = groupURL.appendingPathComponent("TimeLog.sqlite")
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        do {
            let container = try ModelContainer(for: schema, configurations: [configuration])
            seedDefaultCategoriesIfNeeded(in: container)
            return container
        } catch {
            fatalError("Failed to create shared ModelContainer: \(error)")
        }
    }

    static func makeInMemoryForTesting() -> ModelContainer {
        let schema = Schema([Category.self, TimeEntry.self, PlanEntry.self, Memo.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        guard let container = try? ModelContainer(for: schema, configurations: [configuration]) else {
            fatalError("Failed to create in-memory ModelContainer")
        }
        seedDefaultCategoriesIfNeeded(in: container)
        return container
    }

    static func seedDefaultCategoriesIfNeeded(in container: ModelContainer) {
        let context = ModelContext(container)
        let existing = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        guard existing.isEmpty else { return }
        for (index, item) in DefaultCategorySeed.items.enumerated() {
            context.insert(Category(name: item.name, colorHex: item.colorHex, sortOrder: index))
        }
        try? context.save()
    }
}
