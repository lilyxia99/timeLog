import XCTest
import SwiftData

final class MemoPlanConversionTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    // MARK: - Range

    func testRangeUsesGranularityButNeverShorterThanHalfHour() {
        XCTAssertEqual(MemoPlanConversion.range(startMin: 60, granularity: 15).end, 90)
        XCTAssertEqual(MemoPlanConversion.range(startMin: 60, granularity: 60).end, 120)
    }

    func testRangeClampsToEndOfDay() {
        let range = MemoPlanConversion.range(startMin: 1430, granularity: 30)
        XCTAssertEqual(range.end, 1440)
        XCTAssertEqual(range.start, 1410)
    }

    // MARK: - Convert to a new plan block

    func testConvertCarriesMemoTextIntoPlanTodo() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let memo = Memo(date: day, text: "写周报")
        context.insert(memo)
        try context.save()

        let plan = MemoPlanConversion.convert(memo, day: day, category: category, startMin: 540, endMin: 600, in: context)

        XCTAssertEqual(plan?.todo, "写周报")
        XCTAssertEqual(plan?.startMin, 540)
        XCTAssertEqual(plan?.endMin, 600)
    }

    func testConvertConsumesTheMemo() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(Memo(date: day, text: "写周报"))
        try context.save()
        let memo = try XCTUnwrap(try context.fetch(FetchDescriptor<Memo>()).first)

        MemoPlanConversion.convert(memo, day: day, category: category, startMin: 540, endMin: 600, in: context)

        XCTAssertTrue(try context.fetch(FetchDescriptor<Memo>()).isEmpty)
    }

    func testConvertWithoutCategoryKeepsMemoAndCreatesNothing() throws {
        let context = makeContext()
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(Memo(date: day, text: "写周报"))
        try context.save()
        let memo = try XCTUnwrap(try context.fetch(FetchDescriptor<Memo>()).first)

        let plan = MemoPlanConversion.convert(memo, day: day, category: nil, startMin: 540, endMin: 600, in: context)

        XCTAssertNil(plan)
        XCTAssertEqual(try context.fetch(FetchDescriptor<Memo>()).count, 1)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanEntry>()).isEmpty)
    }

    func testConvertOverwritesAnOverlappingPlanLikeANormalPlanDrag() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        context.insert(PlanEntry(category: category, date: day, startMin: 540, endMin: 600, todo: "旧计划"))
        let memo = Memo(date: day, text: "新待办")
        context.insert(memo)
        try context.save()

        MemoPlanConversion.convert(memo, day: day, category: category, startMin: 540, endMin: 600, in: context)

        let plans = try context.fetch(FetchDescriptor<PlanEntry>())
        XCTAssertEqual(plans.count, 1)
        XCTAssertEqual(plans.first?.todo, "新待办")
    }

    // MARK: - Assign onto an existing plan block

    func testAssignPutsMemoTextOnExistingPlanAndKeepsItsTime() throws {
        let context = makeContext()
        let category = try firstCategory(context)
        let day = Calendar.current.startOfDay(for: .now)
        let plan = PlanEntry(category: category, date: day, startMin: 600, endMin: 660, todo: "")
        context.insert(plan)
        let memo = Memo(date: day, text: "改稿")
        context.insert(memo)
        try context.save()

        MemoPlanConversion.assign(memo, to: plan, in: context)

        XCTAssertEqual(plan.todo, "改稿")
        XCTAssertEqual(plan.startMin, 600)
        XCTAssertEqual(plan.endMin, 660)
        XCTAssertTrue(try context.fetch(FetchDescriptor<Memo>()).isEmpty)
    }
}
