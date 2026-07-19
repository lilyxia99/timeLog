import XCTest
import SwiftData

final class AppIntentsTests: XCTestCase {
    func testStartCategoryIntentStartsTrackingForGivenCategory() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)

        var intent = StartCategoryIntent()
        intent.categoryId = cat.id.uuidString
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
