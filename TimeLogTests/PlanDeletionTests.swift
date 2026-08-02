import XCTest
import SwiftData

/// Guards the crash where deleting a plan left other rows pointing at it and
/// SwiftData aborted with "backing data could no longer be found in the store".
final class PlanDeletionTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
    }

    @MainActor
    private func recurringPlanWithHistory(_ context: ModelContext) throws -> PlanEntry {
        let category = try firstCategory(context)
        let start = day(2026, 7, 15)
        let plan = PlanEntry(
            category: category, date: start, startMin: 540, endMin: 600,
            todo: "每天的事", repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(plan)
        try context.save()

        // Give it the things that used to dangle: a completion, a schedule
        // move, and a linked time block.
        PlanCompletionService.setDone(
            true, for: plan, on: day(2026, 7, 16),
            completions: try context.fetch(FetchDescriptor<PlanCompletion>()), in: context
        )
        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)
        let entry = TimeEntry(
            category: category, linkedPlan: plan,
            startTs: start.addingTimeInterval(540 * 60),
            endTs: start.addingTimeInterval(600 * 60)
        )
        context.insert(entry)
        try context.save()
        return plan
    }

    // MARK: - Deleting

    @MainActor
    func testDeletingAPlanRemovesItsCompletions() throws {
        let context = makeContext()
        let plan = try recurringPlanWithHistory(context)

        PlanDeletion.delete(plan, in: context)
        try context.save()

        XCTAssertTrue(
            try context.fetch(FetchDescriptor<PlanCompletion>()).isEmpty,
            "an orphan completion is what crashed the todo list"
        )
    }

    @MainActor
    func testDeletingAPlanRemovesItsScheduleSegments() throws {
        let context = makeContext()
        let plan = try recurringPlanWithHistory(context)

        PlanDeletion.delete(plan, in: context)
        try context.save()

        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanScheduleSegment>()).isEmpty)
    }

    @MainActor
    func testDeletingAPlanUnlinksTimeBlocksButKeepsThem() throws {
        let context = makeContext()
        let plan = try recurringPlanWithHistory(context)

        PlanDeletion.delete(plan, in: context)
        try context.save()

        let entries = try context.fetch(FetchDescriptor<TimeEntry>())
        XCTAssertEqual(entries.count, 1, "the recorded time block is the user's data and must survive")
        XCTAssertNil(entries.first?.linkedPlanID)
        XCTAssertNil(entries.first?.linkedPlan)
    }

    /// The exact sequence the user hit: recording a plan block that fully
    /// covers a recurring plan deletes that plan.
    @MainActor
    func testOverwritingARecurringPlanLeavesNoOrphans() throws {
        let context = makeContext()
        _ = try recurringPlanWithHistory(context)
        let category = try firstCategory(context)

        PlanAssignment.commit(
            category: category, day: day(2026, 7, 15),
            startMin: 500, endMin: 700, in: context
        )
        try context.save()

        let orphanCompletions = try context.fetch(FetchDescriptor<PlanCompletion>())
        let livePlanIDs = Set(try context.fetch(FetchDescriptor<PlanEntry>()).map(\.id))
        for completion in orphanCompletions {
            XCTAssertTrue(
                livePlanIDs.contains(completion.planID),
                "a completion outlived its plan — this is the crash"
            )
        }
    }

    // MARK: - Repairing an already-broken store

    @MainActor
    func testPruneRemovesCompletionsWhosePlanIsGone() throws {
        let context = makeContext()
        let plan = try recurringPlanWithHistory(context)
        // Simulate the old unsafe deletion.
        context.delete(plan)
        try context.save()

        let removed = PlanDeletion.pruneOrphans(in: context)

        XCTAssertGreaterThan(removed, 0)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanCompletion>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanScheduleSegment>()).isEmpty)
    }

    @MainActor
    func testPruneLeavesHealthyDataAlone() throws {
        let context = makeContext()
        _ = try recurringPlanWithHistory(context)

        let removed = PlanDeletion.pruneOrphans(in: context)

        XCTAssertEqual(removed, 0, "nothing is orphaned, so nothing may be touched")
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlanCompletion>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<PlanScheduleSegment>()).count, 1)
        XCTAssertEqual(try context.fetch(FetchDescriptor<TimeEntry>()).count, 1)
    }

    @MainActor
    func testPruneIsIdempotent() throws {
        let context = makeContext()
        let plan = try recurringPlanWithHistory(context)
        context.delete(plan)
        try context.save()

        XCTAssertGreaterThan(PlanDeletion.pruneOrphans(in: context), 0)
        XCTAssertEqual(PlanDeletion.pruneOrphans(in: context), 0, "a second launch must be a no-op")
    }

    @MainActor
    func testLinkedPlanIDMirrorTracksAssignment() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let plan = PlanEntry(category: category, date: day(2026, 7, 15), startMin: 540, endMin: 600)
        let entry = TimeEntry(category: category, startTs: .now)
        context.insert(plan)
        context.insert(entry)
        try context.save()

        entry.setLinkedPlan(plan)
        XCTAssertEqual(entry.linkedPlanID, plan.id)

        entry.setLinkedPlan(nil)
        XCTAssertNil(entry.linkedPlanID)
    }
}
