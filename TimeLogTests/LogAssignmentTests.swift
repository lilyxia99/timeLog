import XCTest
import SwiftData

final class LogAssignmentTests: XCTestCase {
    func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    func testCommitCreatesEntryWhenNoOverlap() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let start = day.addingTimeInterval(3600)
        let end = day.addingTimeInterval(7200)

        LogAssignment.commit(category: cat, startTs: start, endTs: end, in: context)

        let all = try context.fetch(FetchDescriptor<TimeEntry>())
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.startTs, start)
        XCTAssertEqual(all.first?.endTs, end)
    }

    func testOverlappingClosedEntriesExcludesRunningEntry() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let running = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: nil)
        context.insert(running)
        try context.save()

        let overlapping = LogAssignment.overlappingClosedEntries(
            startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200), in: context
        )
        XCTAssertTrue(overlapping.isEmpty, "a still-running entry must not appear in the confirm-overwrite list")
    }

    func testOverlappingClosedEntriesIncludesClosedOverlap() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let closed = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200))
        context.insert(closed)
        try context.save()

        let overlapping = LogAssignment.overlappingClosedEntries(
            startTs: day.addingTimeInterval(5400), endTs: day.addingTimeInterval(9000), in: context
        )
        XCTAssertEqual(overlapping.count, 1)
    }

    func testCommitDropsRunningEntryThatStartsWithinNewRange() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let running = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: nil)
        context.insert(running)
        try context.save()

        LogAssignment.commit(
            category: cat, startTs: day.addingTimeInterval(1800), endTs: day.addingTimeInterval(5400),
            in: context, now: day.addingTimeInterval(6000)
        )

        let all = try context.fetch(FetchDescriptor<TimeEntry>())
        XCTAssertEqual(all.count, 1, "the running entry should be dropped entirely, leaving only the new entry")
        XCTAssertEqual(all.first?.startTs, day.addingTimeInterval(1800))
        XCTAssertEqual(all.first?.endTs, day.addingTimeInterval(5400))
    }

    func testCommitDropsFullyContainedClosedEntry() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let contained = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(5400))
        context.insert(contained)
        try context.save()

        LogAssignment.commit(category: cat, startTs: day.addingTimeInterval(1800), endTs: day.addingTimeInterval(7200), in: context)

        let all = try context.fetch(FetchDescriptor<TimeEntry>())
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.startTs, day.addingTimeInterval(1800))
        XCTAssertEqual(all.first?.endTs, day.addingTimeInterval(7200))
    }

    func testCommitSplitsEntryThatFullyContainsNewRange() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let wide = TimeEntry(category: cat, startTs: day, endTs: day.addingTimeInterval(10800), notes: "original")
        context.insert(wide)
        try context.save()

        LogAssignment.commit(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(5400), in: context)

        let all = try context.fetch(FetchDescriptor<TimeEntry>()).sorted { $0.startTs < $1.startTs }
        XCTAssertEqual(all.count, 3, "original entry splits into a before-part and an after-part, plus the new middle entry")
        XCTAssertEqual(all[0].startTs, day)
        XCTAssertEqual(all[0].endTs, day.addingTimeInterval(3600))
        XCTAssertEqual(all[1].startTs, day.addingTimeInterval(3600))
        XCTAssertEqual(all[1].endTs, day.addingTimeInterval(5400))
        XCTAssertEqual(all[2].startTs, day.addingTimeInterval(5400))
        XCTAssertEqual(all[2].endTs, day.addingTimeInterval(10800))
    }

    func testCommitTrimsEndOfEntryThatStartsBeforeRange() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let leading = TimeEntry(category: cat, startTs: day, endTs: day.addingTimeInterval(5400))
        context.insert(leading)
        try context.save()

        LogAssignment.commit(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200), in: context)

        let all = try context.fetch(FetchDescriptor<TimeEntry>()).sorted { $0.startTs < $1.startTs }
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[0].startTs, day)
        XCTAssertEqual(all[0].endTs, day.addingTimeInterval(3600))
    }

    func testCommitTrimsStartOfEntryThatEndsAfterRange() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let trailing = TimeEntry(category: cat, startTs: day.addingTimeInterval(5400), endTs: day.addingTimeInterval(10800))
        context.insert(trailing)
        try context.save()

        LogAssignment.commit(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200), in: context)

        let all = try context.fetch(FetchDescriptor<TimeEntry>()).sorted { $0.startTs < $1.startTs }
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[1].startTs, day.addingTimeInterval(7200))
        XCTAssertEqual(all[1].endTs, day.addingTimeInterval(10800))
    }
}
