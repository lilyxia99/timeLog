import XCTest
import SwiftData

/// Restoring a backup replaces the store with rows that reuse their original
/// ids. Those ids are `@Attribute(.unique)`, so the wipe has to be committed
/// before the re-insert — otherwise the save fails and nothing is restored.
final class BackupRestoreRoundTripTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
    }

    /// Mirrors the restore sequence: delete everything, save, then re-insert
    /// the same ids.
    private func wipeThenReinsert(
        in context: ModelContext,
        savingBetween: Bool,
        planID: UUID,
        categoryID: UUID
    ) throws {
        for entry in try context.fetch(FetchDescriptor<TimeEntry>()) {
            entry.setLinkedPlan(nil)
            context.delete(entry)
        }
        for completion in try context.fetch(FetchDescriptor<PlanCompletion>()) {
            completion.plan = nil
            context.delete(completion)
        }
        for segment in try context.fetch(FetchDescriptor<PlanScheduleSegment>()) {
            context.delete(segment)
        }
        for plan in try context.fetch(FetchDescriptor<PlanEntry>()) { context.delete(plan) }
        for category in try context.fetch(FetchDescriptor<Category>()) { context.delete(category) }

        if savingBetween { try context.save() }

        let category = Category(id: categoryID, name: "恢复的分类", colorHex: "#FF0000", sortOrder: 0)
        context.insert(category)
        let plan = PlanEntry(
            id: planID, category: category, date: day(2026, 7, 15),
            startMin: 540, endMin: 600, todo: "恢复的重复待办",
            repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(plan)
        context.insert(PlanCompletion(plan: plan, date: day(2026, 7, 16)))
        try context.save()
    }

    @MainActor
    func testRestoreReusingTheSameIDsSucceeds() throws {
        let context = makeContext()
        let planID = UUID()
        let categoryID = UUID()

        // Seed a store that already holds those ids, like a real device would.
        let category = Category(id: categoryID, name: "原分类", colorHex: "#00FF00", sortOrder: 0)
        context.insert(category)
        let plan = PlanEntry(
            id: planID, category: category, date: day(2026, 7, 15),
            startMin: 540, endMin: 600, todo: "原待办",
            repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(plan)
        context.insert(PlanCompletion(plan: plan, date: day(2026, 7, 16)))
        try context.save()

        XCTAssertNoThrow(
            try wipeThenReinsert(in: context, savingBetween: true, planID: planID, categoryID: categoryID),
            "restoring rows under their original ids must not fail"
        )

        let plans = try context.fetch(FetchDescriptor<PlanEntry>())
        XCTAssertEqual(plans.count, 1)
        XCTAssertEqual(plans.first?.todo, "恢复的重复待办")
        XCTAssertEqual(plans.first?.id, planID)
    }

    @MainActor
    func testRestoreLeavesNoDuplicatesOrOrphans() throws {
        let context = makeContext()
        let planID = UUID()
        let categoryID = UUID()

        let category = Category(id: categoryID, name: "原分类", colorHex: "#00FF00", sortOrder: 0)
        context.insert(category)
        let plan = PlanEntry(id: planID, category: category, date: day(2026, 7, 15),
                             startMin: 540, endMin: 600, repeatType: PlanRepeatType.daily.rawValue)
        context.insert(plan)
        let entry = TimeEntry(category: category, linkedPlan: plan, startTs: day(2026, 7, 15))
        context.insert(entry)
        context.insert(PlanCompletion(plan: plan, date: day(2026, 7, 16)))
        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)
        try context.save()

        try wipeThenReinsert(in: context, savingBetween: true, planID: planID, categoryID: categoryID)

        XCTAssertEqual(try context.fetch(FetchDescriptor<PlanEntry>()).count, 1, "no duplicate plans")
        XCTAssertEqual(try context.fetch(FetchDescriptor<Category>()).count, 1, "no duplicate categories")
        XCTAssertTrue(try context.fetch(FetchDescriptor<TimeEntry>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanScheduleSegment>()).isEmpty)

        // Every surviving completion belongs to a plan that still exists.
        let livePlanIDs = Set(try context.fetch(FetchDescriptor<PlanEntry>()).map(\.id))
        for completion in try context.fetch(FetchDescriptor<PlanCompletion>()) {
            XCTAssertTrue(livePlanIDs.contains(completion.planID))
        }
        XCTAssertEqual(PlanDeletion.pruneOrphans(in: context), 0, "a restore must not leave orphans behind")
    }
}
