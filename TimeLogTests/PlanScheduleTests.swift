import XCTest
import SwiftData

final class PlanScheduleTests: XCTestCase {
    private let calendar = Calendar.current

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func key(_ y: Int, _ m: Int, _ d: Int) -> Int {
        PlanCompletion.dayKey(for: day(y, m, d), calendar: calendar)
    }

    // MARK: - Resolving times

    func testWithoutAnyMoveEveryDayUsesTheBaseTime() {
        let times = PlanSchedule.effectiveTimes(
            base: (540, 600), segments: [], on: key(2026, 7, 20)
        )
        XCTAssertEqual(times.startMin, 540)
        XCTAssertEqual(times.endMin, 600)
    }

    func testDaysBeforeTheMoveKeepTheOldTime() {
        let segments = [PlanSchedule.Segment(dayKey: key(2026, 7, 20), startMin: 780, endMin: 840)]
        let past = PlanSchedule.effectiveTimes(base: (540, 600), segments: segments, on: key(2026, 7, 19))
        XCTAssertEqual(past.startMin, 540, "history must not be rewritten")
        XCTAssertEqual(past.endMin, 600)
    }

    func testTheMoveDayItselfAndAfterUseTheNewTime() {
        let segments = [PlanSchedule.Segment(dayKey: key(2026, 7, 20), startMin: 780, endMin: 840)]
        for target in [key(2026, 7, 20), key(2026, 7, 21), key(2026, 12, 31)] {
            let times = PlanSchedule.effectiveTimes(base: (540, 600), segments: segments, on: target)
            XCTAssertEqual(times.startMin, 780)
            XCTAssertEqual(times.endMin, 840)
        }
    }

    func testTheLatestApplicableMoveWins() {
        let segments = [
            PlanSchedule.Segment(dayKey: key(2026, 7, 20), startMin: 780, endMin: 840),
            PlanSchedule.Segment(dayKey: key(2026, 8, 1), startMin: 900, endMin: 960)
        ]
        XCTAssertEqual(
            PlanSchedule.effectiveTimes(base: (540, 600), segments: segments, on: key(2026, 7, 25)).startMin,
            780
        )
        XCTAssertEqual(
            PlanSchedule.effectiveTimes(base: (540, 600), segments: segments, on: key(2026, 8, 5)).startMin,
            900
        )
    }

    func testSegmentOrderInTheArrayDoesNotMatter() {
        let unordered = [
            PlanSchedule.Segment(dayKey: key(2026, 8, 1), startMin: 900, endMin: 960),
            PlanSchedule.Segment(dayKey: key(2026, 7, 20), startMin: 780, endMin: 840)
        ]
        XCTAssertEqual(
            PlanSchedule.effectiveTimes(base: (540, 600), segments: unordered, on: key(2026, 7, 25)).startMin,
            780
        )
    }

    // MARK: - Deciding what a move does

    func testMovingOnOrBeforeTheFirstDayJustRewritesTheBase() {
        let start = key(2026, 7, 15)
        XCTAssertEqual(
            PlanSchedule.moveOutcome(planStartDayKey: start, segments: [], movingOn: start),
            .updateBase
        )
        XCTAssertEqual(
            PlanSchedule.moveOutcome(planStartDayKey: start, segments: [], movingOn: key(2026, 7, 1)),
            .updateBase
        )
    }

    func testMovingOnALaterDayAddsASegment() {
        XCTAssertEqual(
            PlanSchedule.moveOutcome(planStartDayKey: key(2026, 7, 15), segments: [], movingOn: key(2026, 7, 20)),
            .insertSegment(dayKey: key(2026, 7, 20))
        )
    }

    func testMovingTwiceOnTheSameDayReusesThatSegment() {
        let existing = [PlanSchedule.Segment(dayKey: key(2026, 7, 20), startMin: 780, endMin: 840)]
        XCTAssertEqual(
            PlanSchedule.moveOutcome(
                planStartDayKey: key(2026, 7, 15), segments: existing, movingOn: key(2026, 7, 20)
            ),
            .updateSegment(dayKey: key(2026, 7, 20)),
            "repeated moves on one day must not pile up segments"
        )
    }

    // MARK: - Against the store

    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func recurringPlan(_ context: ModelContext, from: Date) throws -> PlanEntry {
        let category = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first
        )
        let plan = PlanEntry(
            category: category, date: from, startMin: 540, endMin: 600,
            todo: "每天的事", repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(plan)
        try context.save()
        return plan
    }

    func testMovingARecurringPlanLeavesPastOccurrencesAlone() throws {
        let context = makeContext()
        let start = day(2026, 7, 15)
        let plan = try recurringPlan(context, from: start)

        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        let segments = try context.fetch(FetchDescriptor<PlanScheduleSegment>())
        XCTAssertEqual(plan.startMin, 540, "base timing is untouched, so history stays put")
        XCTAssertEqual(
            PlanSchedule.times(for: plan, on: day(2026, 7, 18), segments: segments).startMin, 540
        )
        XCTAssertEqual(
            PlanSchedule.times(for: plan, on: day(2026, 7, 22), segments: segments).startMin, 780
        )
    }

    func testMovingDoesNotCreateASecondTodo() throws {
        let context = makeContext()
        let plan = try recurringPlan(context, from: day(2026, 7, 15))

        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        XCTAssertEqual(
            try context.fetch(FetchDescriptor<PlanEntry>()).count, 1,
            "there must still be exactly one recurring todo"
        )
    }

    @MainActor
    func testCompletionsStayAttachedAcrossAMove() throws {
        let context = makeContext()
        let plan = try recurringPlan(context, from: day(2026, 7, 15))
        let completions = try context.fetch(FetchDescriptor<PlanCompletion>())
        PlanCompletionService.setDone(true, for: plan, on: day(2026, 7, 16),
                                      completions: completions, in: context)

        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        let after = try context.fetch(FetchDescriptor<PlanCompletion>())
        XCTAssertTrue(
            PlanCompletionService.isDone(plan, on: day(2026, 7, 16), completions: after),
            "the completed past occurrence must still be completed, on the same plan"
        )
    }

    func testRepeatedMovesOnTheSameDayDoNotAccumulate() throws {
        let context = makeContext()
        let plan = try recurringPlan(context, from: day(2026, 7, 15))
        let moveDay = day(2026, 7, 20)

        PlanSchedule.move(plan, on: moveDay, startMin: 780, endMin: 840, segments: [], in: context)
        var segments = try context.fetch(FetchDescriptor<PlanScheduleSegment>())
        PlanSchedule.move(plan, on: moveDay, startMin: 900, endMin: 960, segments: segments, in: context)

        segments = try context.fetch(FetchDescriptor<PlanScheduleSegment>())
        XCTAssertEqual(segments.count, 1)
        XCTAssertEqual(PlanSchedule.times(for: plan, on: moveDay, segments: segments).startMin, 900)
    }

    func testMovingOnTheFirstDayUpdatesTheBaseInsteadOfAddingHistory() throws {
        let context = makeContext()
        let start = day(2026, 7, 15)
        let plan = try recurringPlan(context, from: start)

        PlanSchedule.move(plan, on: start, startMin: 780, endMin: 840, segments: [], in: context)

        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanScheduleSegment>()).isEmpty)
        XCTAssertEqual(plan.startMin, 780)
    }

    func testNonRecurringPlanMovesOutrightWithNoSegments() throws {
        let context = makeContext()
        let category = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first
        )
        let plan = PlanEntry(category: category, date: day(2026, 7, 15), startMin: 540, endMin: 600)
        context.insert(plan)
        try context.save()

        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        XCTAssertEqual(plan.startMin, 780)
        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanScheduleSegment>()).isEmpty)
    }

    func testDeletingAPlanRemovesItsScheduleHistory() throws {
        let context = makeContext()
        let plan = try recurringPlan(context, from: day(2026, 7, 15))
        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        let segments = try context.fetch(FetchDescriptor<PlanScheduleSegment>())
        PlanSchedule.deleteSegments(for: plan, segments: segments, in: context)
        try context.save()

        XCTAssertTrue(try context.fetch(FetchDescriptor<PlanScheduleSegment>()).isEmpty)
    }

    // MARK: - Occupancy follows the day's effective times

    /// The reported bug: a recurring plan moved to the afternoon still blocked
    /// its old morning slot, so drawing on visibly empty space asked to
    /// overwrite it.
    @MainActor
    func testMovedRecurringPlanNoLongerOccupiesItsOldSlot() throws {
        let context = makeContext()
        let plan = try recurringPlan(context, from: day(2026, 7, 15))   // 09:00–10:00
        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        let oldSlot = PlanAssignment.overlappingPlans(
            startMin: 540, endMin: 600, day: day(2026, 7, 20), in: context
        )
        XCTAssertTrue(oldSlot.isEmpty, "09:00 is empty on this day — nothing to overwrite")

        let newSlot = PlanAssignment.overlappingPlans(
            startMin: 780, endMin: 840, day: day(2026, 7, 20), in: context
        )
        XCTAssertEqual(newSlot.map(\.id), [plan.id], "it does occupy where it is drawn")
    }

    @MainActor
    func testDaysBeforeTheMoveStillOccupyTheOriginalSlot() throws {
        let context = makeContext()
        let plan = try recurringPlan(context, from: day(2026, 7, 15))
        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        let before = PlanAssignment.overlappingPlans(
            startMin: 540, endMin: 600, day: day(2026, 7, 18), in: context
        )
        XCTAssertEqual(before.map(\.id), [plan.id], "history keeps its original slot")
    }

    @MainActor
    func testRecordingOverTheOldSlotDoesNotTouchTheMovedPlan() throws {
        let context = makeContext()
        let plan = try recurringPlan(context, from: day(2026, 7, 15))
        let category = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first
        )
        PlanSchedule.move(plan, on: day(2026, 7, 20), startMin: 780, endMin: 840,
                          segments: [], in: context)

        PlanAssignment.commit(category: category, day: day(2026, 7, 20),
                              startMin: 540, endMin: 600, in: context)

        XCTAssertNotNil(
            try context.fetch(FetchDescriptor<PlanEntry>()).first { $0.id == plan.id },
            "the recurring plan sits elsewhere that day and must survive untouched"
        )
        let segments = try context.fetch(FetchDescriptor<PlanScheduleSegment>())
        let times = PlanSchedule.times(for: plan, on: day(2026, 7, 20), segments: segments)
        XCTAssertEqual(times.startMin, 780)
        XCTAssertEqual(times.endMin, 840)
    }
}
