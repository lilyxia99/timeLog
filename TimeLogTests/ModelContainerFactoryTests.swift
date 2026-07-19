import XCTest
import SwiftData

final class ModelContainerFactoryTests: XCTestCase {
    func testInMemoryContainerSeedsTenDefaultCategories() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let categories = try context.fetch(FetchDescriptor<Category>())
        XCTAssertEqual(categories.count, 10)
        XCTAssertTrue(categories.contains { $0.name == "创作" && $0.colorHex == "#E2637A" })
        XCTAssertTrue(categories.contains { $0.name == "狗" && $0.colorHex == "#8A7A2E" })
    }

    func testSeedingIsIdempotent() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        ModelContainerFactory.seedDefaultCategoriesIfNeeded(in: container)
        let categories = try context.fetch(FetchDescriptor<Category>())
        XCTAssertEqual(categories.count, 10, "seeding twice must not duplicate categories")
    }

    func testTimeEntryIsRunningReflectsNilEndTs() {
        let cat = Category(name: "test", colorHex: "#000000", sortOrder: 0)
        let running = TimeEntry(category: cat, startTs: .now, endTs: nil)
        let finished = TimeEntry(category: cat, startTs: .now, endTs: .now)
        XCTAssertTrue(running.isRunning)
        XCTAssertFalse(finished.isRunning)
    }
}
