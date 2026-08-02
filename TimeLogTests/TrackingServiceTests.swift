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

    func testRemainingMsIsTimeUntilNextMidnight() throws {
        let context = makeContext()
        let dayStart = Calendar.current.startOfDay(for: Date())
        let now = dayStart.addingTimeInterval(9 * 3600)
        let dayEnd = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: dayStart))

        let remaining = TrackingService.remainingMs(for: dayStart, in: context, now: now)
        XCTAssertEqual(remaining, dayEnd.timeIntervalSince(now) * 1000, accuracy: 1)
    }

    func testRemainingMsClampsAtZero() throws {
        let context = makeContext()
        let dayStart = Calendar.current.startOfDay(for: Date())
        let dayEnd = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: dayStart))

        let remaining = TrackingService.remainingMs(for: dayStart, in: context, now: dayEnd.addingTimeInterval(60))
        XCTAssertEqual(remaining, 0)
    }

    func testStartingClosesEveryDuplicateRunningEntry() throws {
        let context = makeContext()
        let categories = try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))
        let first = try XCTUnwrap(categories.first)
        let second = try XCTUnwrap(categories.dropFirst().first)
        let now = Date()
        let older = TimeEntry(category: first, startTs: now.addingTimeInterval(-120))
        let newer = TimeEntry(category: first, startTs: now.addingTimeInterval(-60))
        context.insert(older)
        context.insert(newer)
        try context.save()

        let started = TrackingService.start(category: second, in: context, now: now)

        XCTAssertEqual(older.endTs, now)
        XCTAssertEqual(newer.endTs, now)
        XCTAssertEqual(TrackingService.runningEntry(in: context)?.id, started.id)
    }

    func testRunningEntryChoosesMostRecentlyStartedWhenDuplicatesExist() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let now = Date()
        let older = TimeEntry(category: cat, startTs: now.addingTimeInterval(-120))
        let newer = TimeEntry(category: cat, startTs: now.addingTimeInterval(-60))
        context.insert(older)
        context.insert(newer)
        try context.save()

        XCTAssertEqual(TrackingService.runningEntry(in: context)?.id, newer.id)
    }

    func testRemainingMsDoesNotDependOnLoggedEntries() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let dayStart = Calendar.current.startOfDay(for: Date())
        let now = dayStart.addingTimeInterval(9 * 3600)
        let dayEnd = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: dayStart))
        context.insert(TimeEntry(category: cat, startTs: dayStart, endTs: dayStart.addingTimeInterval(3600)))
        context.insert(TimeEntry(category: cat, startTs: dayStart.addingTimeInterval(1800), endTs: dayStart.addingTimeInterval(5400)))
        try context.save()

        let remaining = TrackingService.remainingMs(for: dayStart, in: context, now: now)

        XCTAssertEqual(remaining, dayEnd.timeIntervalSince(now) * 1000, accuracy: 1)
    }
}
