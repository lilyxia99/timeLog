import XCTest
import SwiftData

/// Covers carrying a linked plan's todo text into the time block's notes.
final class PlanLinkingNotesTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    // MARK: - appendedNotes

    func testAppendsOnItsOwnLine() {
        XCTAssertEqual(PlanLinking.appendedNotes("已有内容", adding: "写周报"), "已有内容\n写周报")
    }

    func testAppendingToEmptyNotesDoesNotLeadWithNewline() {
        XCTAssertEqual(PlanLinking.appendedNotes("", adding: "写周报"), "写周报")
    }

    func testBlankTodoLeavesNotesUnchanged() {
        XCTAssertEqual(PlanLinking.appendedNotes("已有内容", adding: "   "), "已有内容")
    }

    func testAlreadyPresentTextIsNotDuplicated() {
        XCTAssertEqual(PlanLinking.appendedNotes("写周报", adding: "写周报"), "写周报")
        XCTAssertEqual(PlanLinking.appendedNotes("别的\n写周报", adding: "写周报"), "别的\n写周报")
    }

    // MARK: - link

    func testLinkCopiesPlanTodoIntoEntryNotes() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let plan = PlanEntry(category: category, date: day, startMin: 540, endMin: 600, todo: "写周报")
        let entry = TimeEntry(
            category: category,
            startTs: day.addingTimeInterval(540 * 60),
            endTs: day.addingTimeInterval(600 * 60),
            notes: "本来的备注"
        )
        context.insert(plan)
        context.insert(entry)
        try context.save()

        PlanLinking.link(entry: entry, to: plan, in: context)

        XCTAssertEqual(entry.notes, "本来的备注\n写周报")
        XCTAssertEqual(entry.linkedPlan?.id, plan.id)
    }

    func testLinkingTwiceDoesNotDuplicateTheTodo() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let plan = PlanEntry(category: category, date: day, startMin: 540, endMin: 600, todo: "写周报")
        let entry = TimeEntry(category: category, startTs: day, endTs: day.addingTimeInterval(3600), notes: "")
        context.insert(plan)
        context.insert(entry)
        try context.save()

        PlanLinking.link(entry: entry, to: plan, in: context)
        PlanLinking.link(entry: entry, to: plan, in: context)

        XCTAssertEqual(entry.notes, "写周报")
    }
}

/// Covers moving an existing plan block onto other plan blocks.
final class PlanAssignmentMoveTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    func testMoveKeepsTodoAndOverwritesCoveredPlan() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let moving = PlanEntry(category: category, date: day, startMin: 60, endMin: 120, todo: "我要移动")
        let victim = PlanEntry(category: category, date: day, startMin: 600, endMin: 660, todo: "被覆盖")
        context.insert(moving)
        context.insert(victim)
        try context.save()

        PlanAssignment.move(planID: moving.id, day: day, startMin: 600, endMin: 660, in: context)

        let plans = try context.fetch(FetchDescriptor<PlanEntry>())
        XCTAssertEqual(plans.count, 1)
        XCTAssertEqual(plans.first?.todo, "我要移动")
        XCTAssertEqual(plans.first?.startMin, 600)
    }

    func testMoveTrimsAPartiallyOverlappedNeighbour() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let moving = PlanEntry(category: category, date: day, startMin: 60, endMin: 120, todo: "移动")
        let neighbour = PlanEntry(category: category, date: day, startMin: 600, endMin: 700, todo: "邻居")
        context.insert(moving)
        context.insert(neighbour)
        try context.save()

        PlanAssignment.move(planID: moving.id, day: day, startMin: 560, endMin: 620, in: context)

        XCTAssertEqual(neighbour.startMin, 620)
        XCTAssertEqual(neighbour.endMin, 700)
        XCTAssertEqual(moving.startMin, 560)
    }

    func testMoveIntoGapsOnlyLandsInTheBlankPartAndLeavesOthersAlone() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let moving = PlanEntry(category: category, date: day, startMin: 60, endMin: 120, todo: "移动")
        let occupant = PlanEntry(category: category, date: day, startMin: 600, endMin: 620, todo: "占位")
        context.insert(moving)
        context.insert(occupant)
        try context.save()

        // Target 590–680 is blocked at 600–620; the biggest gap is 620–680.
        PlanAssignment.moveIntoGapsOnly(planID: moving.id, day: day, startMin: 590, endMin: 680, in: context)

        XCTAssertEqual(occupant.startMin, 600, "existing plan must be untouched")
        XCTAssertEqual(occupant.endMin, 620)
        XCTAssertEqual(moving.startMin, 620)
        XCTAssertEqual(moving.endMin, 680)
    }

    func testMoveIntoGapsOnlyStaysPutWhenTargetIsFullyOccupied() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let moving = PlanEntry(category: category, date: day, startMin: 60, endMin: 120, todo: "移动")
        context.insert(moving)
        context.insert(PlanEntry(category: category, date: day, startMin: 600, endMin: 700, todo: "占满"))
        try context.save()

        PlanAssignment.moveIntoGapsOnly(planID: moving.id, day: day, startMin: 610, endMin: 690, in: context)

        XCTAssertEqual(moving.startMin, 60, "no room, so the block should not move")
        XCTAssertEqual(moving.endMin, 120)
    }
}
