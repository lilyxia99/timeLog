import XCTest
import SwiftData

final class PlanAssignmentTests: XCTestCase {
    func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    func testCommitCreatesPlanWhenNoOverlap() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)

        PlanAssignment.commit(category: cat, day: day, startMin: 60, endMin: 120, in: context)

        let all = try context.fetch(FetchDescriptor<PlanEntry>())
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.startMin, 60)
        XCTAssertEqual(all.first?.endMin, 120)
    }

    func testOverlappingPlansFindsSameDayOverlap() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 60, endMin: 120))
        try context.save()

        let overlapping = PlanAssignment.overlappingPlans(startMin: 90, endMin: 150, day: day, in: context)
        XCTAssertEqual(overlapping.count, 1)
    }

    func testOverlappingPlansIgnoresNonOverlappingRange() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 60, endMin: 120))
        try context.save()

        let overlapping = PlanAssignment.overlappingPlans(startMin: 120, endMin: 180, day: day, in: context)
        XCTAssertTrue(overlapping.isEmpty, "half-open ranges touching at the boundary do not overlap")
    }

    func testCommitDropsFullyContainedPlan() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 60, endMin: 90))
        try context.save()

        PlanAssignment.commit(category: cat, day: day, startMin: 30, endMin: 120, in: context)

        let all = try context.fetch(FetchDescriptor<PlanEntry>())
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.startMin, 30)
        XCTAssertEqual(all.first?.endMin, 120)
    }

    func testCommitSplitsPlanThatFullyContainsNewRangePreservingRepeatRule() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 0, endMin: 180, todo: "original", repeatType: PlanRepeatType.daily.rawValue))
        try context.save()

        PlanAssignment.commit(category: cat, day: day, startMin: 60, endMin: 90, in: context)

        let all = try context.fetch(FetchDescriptor<PlanEntry>()).sorted { $0.startMin < $1.startMin }
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all[0].startMin, 0); XCTAssertEqual(all[0].endMin, 60)
        XCTAssertEqual(all[0].repeatType, PlanRepeatType.daily.rawValue, "split-off remainder keeps the original repeat rule")
        XCTAssertEqual(all[1].startMin, 60); XCTAssertEqual(all[1].endMin, 90)
        XCTAssertEqual(all[2].startMin, 90); XCTAssertEqual(all[2].endMin, 180)
        XCTAssertEqual(all[2].repeatType, PlanRepeatType.daily.rawValue)
    }

    func testCommitTrimsEndOfPlanThatStartsBeforeRange() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 0, endMin: 90))
        try context.save()

        PlanAssignment.commit(category: cat, day: day, startMin: 60, endMin: 120, in: context)

        let all = try context.fetch(FetchDescriptor<PlanEntry>()).sorted { $0.startMin < $1.startMin }
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[0].startMin, 0)
        XCTAssertEqual(all[0].endMin, 60)
    }

    func testCommitTrimsStartOfPlanThatEndsAfterRange() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 90, endMin: 180))
        try context.save()

        PlanAssignment.commit(category: cat, day: day, startMin: 60, endMin: 120, in: context)

        let all = try context.fetch(FetchDescriptor<PlanEntry>()).sorted { $0.startMin < $1.startMin }
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(all[1].startMin, 120)
        XCTAssertEqual(all[1].endMin, 180)
    }

    func testCommitOnlyGapsLeavesOverlappingPlanUntouched() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 60, endMin: 90, todo: "keep me"))
        try context.save()

        PlanAssignment.commitOnlyGaps(category: cat, day: day, startMin: 30, endMin: 120, in: context)

        let all = try context.fetch(FetchDescriptor<PlanEntry>()).sorted { $0.startMin < $1.startMin }
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all[0].startMin, 30); XCTAssertEqual(all[0].endMin, 60)
        XCTAssertEqual(all[1].startMin, 60); XCTAssertEqual(all[1].endMin, 90)
        XCTAssertEqual(all[1].todo, "keep me", "the pre-existing plan must be completely unmodified")
        XCTAssertEqual(all[2].startMin, 90); XCTAssertEqual(all[2].endMin, 120)
    }

    func testCommitOnlyGapsCreatesNothingWhenFullyCovered() throws {
        let context = makeContext()
        let cat = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: cat, date: day, startMin: 0, endMin: 120))
        try context.save()

        PlanAssignment.commitOnlyGaps(category: cat, day: day, startMin: 30, endMin: 90, in: context)

        let all = try context.fetch(FetchDescriptor<PlanEntry>())
        XCTAssertEqual(all.count, 1)
    }
}
