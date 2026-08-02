import XCTest
import SwiftData

/// Linking a plan and a time block must produce the same result whichever one
/// the user picks first, and a later memo link must not wipe what it carried.
final class PlanLinkOrderTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    private func fixture(_ context: ModelContext, todo: String = "写周报", notes: String = "") throws -> (PlanEntry, TimeEntry) {
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let plan = PlanEntry(category: category, date: day, startMin: 540, endMin: 600, todo: todo)
        let entry = TimeEntry(
            category: category,
            startTs: day.addingTimeInterval(540 * 60),
            endTs: day.addingTimeInterval(600 * 60),
            notes: notes
        )
        context.insert(plan)
        context.insert(entry)
        try context.save()
        return (plan, entry)
    }

    func testLinkingCarriesTheTodoRegardlessOfWhichWasPickedFirst() throws {
        // The service takes both objects at once, so "order" is really about
        // the view's state machine — this pins the service half down.
        let contextA = makeContext()
        let (planA, entryA) = try fixture(contextA)
        PlanLinking.link(entry: entryA, to: planA, in: contextA)

        let contextB = makeContext()
        let (planB, entryB) = try fixture(contextB)
        PlanLinking.link(entry: entryB, to: planB, in: contextB)

        XCTAssertEqual(entryA.notes, "写周报")
        XCTAssertEqual(entryB.notes, entryA.notes)
    }

    func testAPlanWithNoTodoTextLinksButAddsNothing() throws {
        let context = makeContext()
        let (plan, entry) = try fixture(context, todo: "", notes: "原有备注")

        PlanLinking.link(entry: entry, to: plan, in: context)

        XCTAssertEqual(entry.linkedPlanID, plan.id, "the link itself still happens")
        XCTAssertEqual(entry.notes, "原有备注", "an empty todo has nothing to contribute")
    }

    /// The real note-loser: linking a memo afterwards used to replace the
    /// block's notes outright, throwing away the plan text just carried over.
    func testLinkingAMemoAfterwardsKeepsThePlansText() throws {
        let context = makeContext()
        let (plan, entry) = try fixture(context)
        PlanLinking.link(entry: entry, to: plan, in: context)
        XCTAssertEqual(entry.notes, "写周报")

        let memo = Memo(date: Calendar.current.startOfDay(for: .now), text: "顺便买牛奶")
        context.insert(memo)
        try context.save()

        MemoLinking.convertAndOverwrite(entry: entry, with: memo, in: context)

        XCTAssertTrue(entry.notes.contains("写周报"), "the plan's todo must survive")
        XCTAssertTrue(entry.notes.contains("顺便买牛奶"), "the memo's text is added too")
    }

    func testLinkingTheSameMemoTwiceDoesNotDuplicateItsText() throws {
        let context = makeContext()
        let (_, entry) = try fixture(context, notes: "")
        let memo = Memo(date: Calendar.current.startOfDay(for: .now), text: "买牛奶")
        context.insert(memo)
        try context.save()

        MemoLinking.convertAndOverwrite(entry: entry, with: memo, in: context)
        MemoLinking.convertAndOverwrite(entry: entry, with: memo, in: context)

        XCTAssertEqual(entry.notes, "买牛奶")
        XCTAssertEqual(entry.linkedMemos.count, 1)
    }
}
