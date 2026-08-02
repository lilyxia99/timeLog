import AppIntents
import SwiftData
import Foundation

/// Represents a tracking category as an AppEntity so Shortcuts can dynamically
/// enumerate all user-defined categories in the "Start Category" action picker.
struct CategoryEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "分类"
    static var defaultQuery = CategoryEntityQuery()

    var id: UUID
    var name: String
    var colorHex: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    init(id: UUID, name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }
}

struct CategoryEntityQuery: EntityQuery {
    /// Called when Shortcuts resolves a saved entity by ID.
    func entities(for identifiers: [UUID]) async throws -> [CategoryEntity] {
        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        return identifiers.compactMap { uuid in
            let descriptor = FetchDescriptor<Category>(predicate: #Predicate { $0.id == uuid })
            return (try? context.fetch(descriptor))?.first.map {
                CategoryEntity(id: $0.id, name: $0.name, colorHex: $0.colorHex)
            }
        }
    }

    /// Called to populate the category picker list in the Shortcuts app.
    func suggestedEntities() async throws -> [CategoryEntity] {
        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let categories = (try? context.fetch(
            FetchDescriptor<Category>(sortBy: [SortDescriptor<Category>(\.sortOrder)])
        )) ?? []
        return categories.map {
            CategoryEntity(id: $0.id, name: $0.name, colorHex: $0.colorHex)
        }
    }
}
