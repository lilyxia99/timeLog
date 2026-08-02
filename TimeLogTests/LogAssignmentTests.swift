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

    func testOverlappingEntriesIncludesRunningEntry() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let running = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: nil)
        context.insert(running)
        try context.save()

        let overlapping = LogAssignment.overlappingEntries(
            startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200),
            in: context, now: day.addingTimeInterval(5000)
        )
        XCTAssertEqual(overlapping.count, 1, "a still-running entry is recorded time too and must surface in the confirm-overwrite list")
    }

    func testOverlappingEntriesIncludesClosedOverlap() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let closed = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200))
        context.insert(closed)
        try context.save()

        let overlapping = LogAssignment.overlappingEntries(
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

    func testCommitOnlyGapsLeavesExistingEntryUntouchedAndFillsAroundIt() throws {
        let context = makeContext()
        let categories = try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))
        let first = categories[0]
        let second = categories[1]
        let day = Calendar.current.startOfDay(for: .now)
        let existing = TimeEntry(category: first, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(5400), notes: "keep me")
        context.insert(existing)
        try context.save()

        LogAssignment.commitOnlyGaps(category: second, startTs: day.addingTimeInterval(1800), endTs: day.addingTimeInterval(7200), in: context)

        let all = try context.fetch(FetchDescriptor<TimeEntry>()).sorted { $0.startTs < $1.startTs }
        XCTAssertEqual(all.count, 3, "original entry preserved untouched, plus two new gap-fill entries")
        XCTAssertEqual(all[0].startTs, day.addingTimeInterval(1800))
        XCTAssertEqual(all[0].endTs, day.addingTimeInterval(3600))
        XCTAssertEqual(all[0].category?.id, second.id)
        XCTAssertEqual(all[1].startTs, day.addingTimeInterval(3600))
        XCTAssertEqual(all[1].endTs, day.addingTimeInterval(5400))
        XCTAssertEqual(all[1].notes, "keep me", "the pre-existing entry must be completely unmodified")
        XCTAssertEqual(all[2].startTs, day.addingTimeInterval(5400))
        XCTAssertEqual(all[2].endTs, day.addingTimeInterval(7200))
        XCTAssertEqual(all[2].category?.id, second.id)
    }

    func testCommitOnlyGapsCreatesNothingWhenFullyCovered() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let existing = TimeEntry(category: cat, startTs: day, endTs: day.addingTimeInterval(7200))
        context.insert(existing)
        try context.save()

        LogAssignment.commitOnlyGaps(category: cat, startTs: day.addingTimeInterval(1800), endTs: day.addingTimeInterval(5400), in: context)

        let all = try context.fetch(FetchDescriptor<TimeEntry>())
        XCTAssertEqual(all.count, 1, "no gaps exist, so nothing new should be created")
    }

    func testCommitOnlyGapsSkipsRunningEntryEntirely() throws {
        let context = makeContext()
        let categories = try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))
        let first = categories[0]
        let second = categories[1]
        let day = Calendar.current.startOfDay(for: .now)
        let running = TimeEntry(category: first, startTs: day.addingTimeInterval(3600), endTs: nil)
        context.insert(running)
        try context.save()

        LogAssignment.commitOnlyGaps(
            category: second, startTs: day.addingTimeInterval(1800), endTs: day.addingTimeInterval(7200),
            in: context, now: day.addingTimeInterval(5400)
        )

        let all = try context.fetch(FetchDescriptor<TimeEntry>()).sorted { $0.startTs < $1.startTs }
        XCTAssertEqual(all.count, 3, "running entry preserved, gap-fill entries created before and after it")
        XCTAssertEqual(all[0].startTs, day.addingTimeInterval(1800))
        XCTAssertEqual(all[0].endTs, day.addingTimeInterval(3600))
        XCTAssertEqual(all[1].startTs, day.addingTimeInterval(3600))
        XCTAssertNil(all[1].endTs, "the running entry must remain running, completely untouched")
        XCTAssertEqual(all[2].startTs, day.addingTimeInterval(5400))
        XCTAssertEqual(all[2].endTs, day.addingTimeInterval(7200))
    }
}
