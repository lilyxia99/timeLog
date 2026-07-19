import XCTest
import SwiftData

final class TrackingServiceTests: XCTestCase {
    func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    func testStartWithNoRunningEntryCreatesRunningEntry() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let entry = TrackingService.start(category: cat, in: context)
        XCTAssertTrue(entry.isRunning)
        XCTAssertEqual(entry.category?.id, cat.id)
        XCTAssertEqual(TrackingService.runningEntry(in: context)?.id, entry.id)
    }

    func testStartingNewCategoryEndsPreviousRunningEntry() throws {
        let context = makeContext()
        let categories = try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))
        let first = try XCTUnwrap(categories.first)
        let second = try XCTUnwrap(categories.dropFirst().first)

        let t0 = Date()
        let firstEntry = TrackingService.start(category: first, in: context, now: t0)
        let t1 = t0.addingTimeInterval(120)
        _ = TrackingService.start(category: second, in: context, now: t1)

        XCTAssertFalse(firstEntry.isRunning)
        XCTAssertEqual(firstEntry.endTs, t1)
        XCTAssertEqual(TrackingService.runningEntry(in: context)?.category?.id, second.id)
    }

    func testStopEndsRunningEntryWithoutStartingNew() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let t0 = Date()
        let entry = TrackingService.start(category: cat, in: context, now: t0)
        let t1 = t0.addingTimeInterval(60)
        TrackingService.stop(in: context, now: t1)

        XCTAssertFalse(entry.isRunning)
        XCTAssertEqual(entry.endTs, t1)
        XCTAssertNil(TrackingService.runningEntry(in: context))
    }

    func testStopWithNoRunningEntryIsANoOp() throws {
        let context = makeContext()
        TrackingService.stop(in: context) // must not crash
        XCTAssertNil(TrackingService.runningEntry(in: context))
    }

    func testRemainingMsIsDayMinusLoggedTime() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let dayStart = Calendar.current.startOfDay(for: Date())
        let t0 = dayStart.addingTimeInterval(3600) // 01:00
        _ = TrackingService.start(category: cat, in: context, now: t0)
        let t1 = t0.addingTimeInterval(1800) // ran 30 min
        TrackingService.stop(in: context, now: t1)

        let remaining = TrackingService.remainingMs(for: dayStart, in: context, now: t1)
        XCTAssertEqual(remaining, 86_400_000 - 1_800_000, accuracy: 1)
    }

    func testRemainingMsClampsAtZero() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let dayStart = Calendar.current.startOfDay(for: Date())
        let entry = TimeEntry(category: cat, startTs: dayStart, endTs: dayStart.addingTimeInterval(90_000))
        context.insert(entry)
        try context.save()

        let remaining = TrackingService.remainingMs(for: dayStart, in: context, now: dayStart.addingTimeInterval(90_000))
        XCTAssertEqual(remaining, 0)
    }
}
