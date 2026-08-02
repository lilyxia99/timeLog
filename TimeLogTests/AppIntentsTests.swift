import XCTest
import SwiftData

final class AppIntentsTests: XCTestCase {
    @MainActor
    func testUpdateCurrentNoteIntentUpdatesRunningEntry() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first
        )
        let entry = TrackingService.start(category: category, in: context)
        var intent = UpdateCurrentNoteIntent()
        intent.note = "快捷指令备注"
        intent.appendToExisting = false
        intent.testContainer = container

        _ = try await intent.perform()

        let verificationContext = ModelContext(container)
        let entryID = entry.id
        let updated = try XCTUnwrap(
            try verificationContext.fetch(
                FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.id == entryID })
            ).first
        )
        XCTAssertEqual(updated.notes, "快捷指令备注")
    }

    @MainActor
    func testUpdateCurrentNoteIntentFallsBackToLatestClosedEntry() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first
        )
        let entry = TimeEntry(
            category: category,
            startTs: Date.now.addingTimeInterval(-120),
            endTs: Date.now.addingTimeInterval(-60),
            notes: "原备注"
        )
        context.insert(entry)
        try context.save()
        var intent = UpdateCurrentNoteIntent()
        intent.note = "追加内容"
        intent.appendToExisting = true
        intent.testContainer = container

        _ = try await intent.perform()

        let verificationContext = ModelContext(container)
        let entryID = entry.id
        let updated = try XCTUnwrap(
            try verificationContext.fetch(
                FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.id == entryID })
            ).first
        )
        XCTAssertEqual(updated.notes, "原备注\n追加内容")
    }
    func testStartCategoryIntentStartsTrackingForGivenCategory() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)

        var intent = StartCategoryIntent()
        intent.category = CategoryEntity(id: cat.id, name: cat.name, colorHex: cat.colorHex)
        intent.testContainer = container

        _ = try await intent.perform()

        let running = TrackingService.runningEntry(in: context)
        XCTAssertEqual(running?.category?.id, cat.id)
    }

    func testStopTrackingIntentEndsRunningEntry() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        TrackingService.start(category: cat, in: context)

        var intent = StopTrackingIntent()
        intent.testContainer = container
        _ = try await intent.perform()

        XCTAssertNil(TrackingService.runningEntry(in: context))
    }
}
