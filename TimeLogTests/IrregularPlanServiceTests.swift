import XCTest
import SwiftData

final class IrregularPlanServiceTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func firstCategory(_ context: ModelContext) throws -> Category {
        try XCTUnwrap(try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first)
    }

    private func day(_ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: d))!
    }

    @discardableResult
    private func series(_ context: ModelContext, todo: String = "备课") throws -> PlanEntry {
        let plan = PlanEntry(
            category: try firstCategory(context), date: day(1),
            startMin: 540, endMin: 600, todo: todo,
            repeatType: PlanRepeatType.irregular.rawValue
        )
        context.insert(plan)
        try context.save()
        return plan
    }

    private func occurrences(_ context: ModelContext) throws -> [IrregularOccurrence] {
        try context.fetch(FetchDescriptor<IrregularOccurrence>())
    }

    // MARK: - Scheduling

    func testAnIrregularSeriesIsNeverPutOnTheCalendarByItself() throws {
        let context = makeContext()
        let plan = try series(context)
        for d in 1...5 {
            XCTAssertFalse(
                PlanRecurrence.occurs(plan, on: day(d)),
                "an irregular todo has no schedule — only recorded days count"
            )
        }
    }

    @MainActor
    func testAdoptingMakesItAppearOnThatDayOnly() throws {
        let context = makeContext()
        let plan = try series(context)

        IrregularPlanService.adopt(
            series: plan, on: day(10), startMin: 600, endMin: 660,
            occurrences: [], in: context
        )
        let all = try occurrences(context)

        XCTAssertTrue(IrregularPlanService.occurs(plan, on: day(10), occurrences: all))
        XCTAssertFalse(IrregularPlanService.occurs(plan, on: day(11), occurrences: all))
    }

    @MainActor
    func testTheOccurrenceCarriesThatDaysTimes() throws {
        let context = makeContext()
        let plan = try series(context)
        IrregularPlanService.adopt(
            series: plan, on: day(10), startMin: 600, endMin: 660,
            occurrences: [], in: context
        )
        let times = IrregularPlanService.times(for: plan, on: day(10), occurrences: try occurrences(context))
        XCTAssertEqual(times?.startMin, 600)
        XCTAssertEqual(times?.endMin, 660)
    }

    @MainActor
    func testAdoptingTwiceOnOneDayUpdatesInsteadOfDuplicating() throws {
        let context = makeContext()
        let plan = try series(context)

        IrregularPlanService.adopt(series: plan, on: day(10), startMin: 600, endMin: 660,
                                   occurrences: [], in: context)
        IrregularPlanService.adopt(series: plan, on: day(10), startMin: 780, endMin: 840,
                                   occurrences: try occurrences(context), in: context)

        let all = try occurrences(context)
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(IrregularPlanService.times(for: plan, on: day(10), occurrences: all)?.startMin, 780)
    }

    @MainActor
    func testRemovingAnOccurrenceLeavesOtherDaysIntact() throws {
        let context = makeContext()
        let plan = try series(context)
        IrregularPlanService.adopt(series: plan, on: day(10), startMin: 600, endMin: 660,
                                   occurrences: [], in: context)
        IrregularPlanService.adopt(series: plan, on: day(11), startMin: 600, endMin: 660,
                                   occurrences: try occurrences(context), in: context)

        IrregularPlanService.removeOccurrence(of: plan, on: day(10),
                                              occurrences: try occurrences(context), in: context)

        let all = try occurrences(context)
        XCTAssertFalse(IrregularPlanService.occurs(plan, on: day(10), occurrences: all))
        XCTAssertTrue(IrregularPlanService.occurs(plan, on: day(11), occurrences: all))
    }

    // MARK: - The picker

    func testOnlyIrregularPlansAreOfferedAsSeries() throws {
        let context = makeContext()
        let irregular = try series(context)
        let daily = PlanEntry(
            category: try firstCategory(context), date: day(1), startMin: 540, endMin: 600,
            todo: "每天的事", repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(daily)
        try context.save()

        let offered = IrregularPlanService.series(in: try context.fetch(FetchDescriptor<PlanEntry>()))
        XCTAssertEqual(offered.map(\.id), [irregular.id])
    }

    // MARK: - Converting a draft into the series

    @MainActor
    func testConvertingMovesTheDraftsTimeOntoTheSeries() throws {
        let context = makeContext()
        let plan = try series(context)
        let category = try firstCategory(context)
        let draft = PlanEntry(category: category, date: day(10), startMin: 780, endMin: 840, todo: "临时")
        context.insert(draft)
        // Time already logged against the draft.
        let entry = TimeEntry(
            category: category, linkedPlan: draft,
            startTs: day(10).addingTimeInterval(780 * 60),
            endTs: day(10).addingTimeInterval(840 * 60)
        )
        context.insert(entry)
        try context.save()

        IrregularPlanService.convert(draft, into: plan, on: day(10),
                                     occurrences: try occurrences(context), in: context)

        XCTAssertEqual(entry.linkedPlanID, plan.id, "logged time must follow the series")
        XCTAssertTrue(IrregularPlanService.occurs(plan, on: day(10), occurrences: try occurrences(context)))
    }

    @MainActor
    func testConvertingRemovesTheThrowawayDraft() throws {
        let context = makeContext()
        let plan = try series(context)
        let draft = PlanEntry(category: try firstCategory(context), date: day(10),
                              startMin: 780, endMin: 840, todo: "临时")
        context.insert(draft)
        try context.save()

        IrregularPlanService.convert(draft, into: plan, on: day(10),
                                     occurrences: try occurrences(context), in: context)

        let plans = try context.fetch(FetchDescriptor<PlanEntry>())
        XCTAssertEqual(plans.map(\.id), [plan.id], "the one-day draft must not linger as its own todo")
    }

    // MARK: - Long-run stats

    @MainActor
    func testTotalAndAveragePerDayAccrueToTheSeries() throws {
        let context = makeContext()
        let plan = try series(context)
        let category = try firstCategory(context)

        // 60 minutes on the 10th, 120 on the 11th.
        for (d, minutes) in [(10, 60.0), (11, 120.0)] {
            let start = day(d).addingTimeInterval(600 * 60)
            let entry = TimeEntry(
                category: category, linkedPlan: plan,
                startTs: start, endTs: start.addingTimeInterval(minutes * 60)
            )
            context.insert(entry)
        }
        try context.save()

        let summary = PlanDurationStats.summary(
            for: plan, entries: try context.fetch(FetchDescriptor<TimeEntry>())
        )
        XCTAssertEqual(summary.totalMs, 180 * 60 * 1000, accuracy: 1)
        XCTAssertEqual(summary.activeDayCount, 2)
        XCTAssertEqual(summary.averageMs, 90 * 60 * 1000, accuracy: 1, "average is per day it happened")
    }

    @MainActor
    func testDeletingTheSeriesTakesItsOccurrencesWithIt() throws {
        let context = makeContext()
        let plan = try series(context)
        IrregularPlanService.adopt(series: plan, on: day(10), startMin: 600, endMin: 660,
                                   occurrences: [], in: context)

        PlanDeletion.delete(plan, in: context)
        try context.save()

        XCTAssertTrue(try occurrences(context).isEmpty)
    }

    // MARK: - Merge candidates

    func testAnOrdinaryTodoIsOfferedEveryIrregularSeries() throws {
        let context = makeContext()
        let a = try series(context, todo: "备课")
        let b = try series(context, todo: "背菜")
        let ordinary = PlanEntry(category: try firstCategory(context), date: day(10),
                                 startMin: 540, endMin: 600, todo: "临时")
        context.insert(ordinary)
        try context.save()

        let candidates = IrregularPlanService.mergeCandidates(
            for: ordinary, in: try context.fetch(FetchDescriptor<PlanEntry>())
        )
        XCTAssertEqual(Set(candidates.map(\.id)), Set([a.id, b.id]))
    }

    func testASeriesIsNeverOfferedAMerge() throws {
        let context = makeContext()
        let a = try series(context, todo: "备课")
        try series(context, todo: "背菜")

        XCTAssertTrue(
            IrregularPlanService.mergeCandidates(
                for: a, in: try context.fetch(FetchDescriptor<PlanEntry>())
            ).isEmpty,
            "merging a series into another would discard the absorbed one's history"
        )
    }

    func testARecurringTodoCanStillBeMergedIn() throws {
        let context = makeContext()
        let a = try series(context, todo: "备课")
        let daily = PlanEntry(category: try firstCategory(context), date: day(1),
                              startMin: 540, endMin: 600, todo: "每天",
                              repeatType: PlanRepeatType.daily.rawValue)
        context.insert(daily)
        try context.save()

        XCTAssertEqual(
            IrregularPlanService.mergeCandidates(
                for: daily, in: try context.fetch(FetchDescriptor<PlanEntry>())
            ).map(\.id),
            [a.id]
        )
    }

    // MARK: - It must never vanish

    /// Turning an existing todo irregular used to remove it from every day at
    /// once: the rule stops matching, and nothing had recorded a day for it.
    @MainActor
    func testTurningATodoIrregularKeepsItOnThatDay() throws {
        let context = makeContext()
        let plan = PlanEntry(category: try firstCategory(context), date: day(10),
                             startMin: 540, endMin: 600, todo: "备课")
        context.insert(plan)
        try context.save()

        // What the editor does when the repeat type is switched.
        plan.repeatType = PlanRepeatType.irregular.rawValue
        IrregularPlanService.adopt(series: plan, on: day(10),
                                   startMin: plan.startMin, endMin: plan.endMin,
                                   occurrences: [], in: context)

        let all = try occurrences(context)
        XCTAssertTrue(
            IrregularPlanService.occurs(plan, on: day(10), occurrences: all),
            "it must stay on the day it was edited on"
        )
        XCTAssertEqual(
            IrregularPlanService.seriesOccurring(
                on: day(10), plans: try context.fetch(FetchDescriptor<PlanEntry>()), occurrences: all
            ).map(\.id),
            [plan.id],
            "and it must come back from the day lookup the views use"
        )
    }

    @MainActor
    func testAnAdoptedSeriesSurfacesForTheDayItWasRecordedOn() throws {
        let context = makeContext()
        let plan = try series(context)
        IrregularPlanService.adopt(series: plan, on: day(12), startMin: 600, endMin: 660,
                                   occurrences: [], in: context)

        let plans = try context.fetch(FetchDescriptor<PlanEntry>())
        let all = try occurrences(context)
        XCTAssertEqual(
            IrregularPlanService.seriesOccurring(on: day(12), plans: plans, occurrences: all).map(\.id),
            [plan.id]
        )
        XCTAssertTrue(
            IrregularPlanService.seriesOccurring(on: day(13), plans: plans, occurrences: all).isEmpty
        )
    }

    @MainActor
    func testConvertingIrregularTodoToRecurringUsesVisibleOccurrenceTime() throws {
        let context = makeContext()
        let plan = try series(context)
        IrregularPlanService.adopt(series: plan, on: day(12), startMin: 780, endMin: 855,
                                   occurrences: [], in: context)

        IrregularPlanService.convertToScheduled(
            plan, repeatType: .daily, on: day(12),
            occurrences: try occurrences(context), in: context
        )

        XCTAssertEqual(plan.repeatType, PlanRepeatType.daily.rawValue)
        XCTAssertEqual(plan.date, Calendar.current.startOfDay(for: day(12)))
        XCTAssertEqual(plan.startMin, 780)
        XCTAssertEqual(plan.endMin, 855)
        XCTAssertTrue(try occurrences(context).isEmpty)
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: day(13)))
    }
}
