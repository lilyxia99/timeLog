import XCTest

final class PlanRecurrenceTests: XCTestCase {
    let calendar = Calendar.current

    func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func makePlan(anchor: Date, type: PlanRepeatType) -> PlanEntry {
        PlanEntry(category: nil, date: anchor, startMin: 540, endMin: 600, repeatType: type.rawValue)
    }

    func testNoneOccursOnlyOnAnchorDay() {
        let plan = makePlan(anchor: date(2026, 7, 19), type: .none)
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 19)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 7, 20)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 7, 18)))
    }

    func testDailyOccursOnAndAfterAnchor() {
        let plan = makePlan(anchor: date(2026, 7, 19), type: .daily)
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 19)))
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 8, 1)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 7, 18)))
    }

    func testSkippedOccurrenceHidesOnlyThatDay() {
        let plan = makePlan(anchor: date(2026, 7, 19), type: .daily)
        let hiddenDay = date(2026, 7, 21)
        let skipped = PlanSkippedOccurrence(planID: plan.id, date: hiddenDay, calendar: calendar)

        XCTAssertFalse(PlanOccurrenceService.occurs(plan, on: hiddenDay, skipped: [skipped], calendar: calendar))
        XCTAssertTrue(PlanOccurrenceService.occurs(plan, on: date(2026, 7, 22), skipped: [skipped], calendar: calendar))
    }

    func testEveryNDays() {
        let plan = makePlan(anchor: date(2026, 7, 19), type: .everyN)
        plan.everyN = 2
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 19)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 7, 20)))
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 21)))
    }

    func testWeeklyWithMask() {
        // 2026-07-19 is a Sunday. Mask Monday (bit 0) + Wednesday (bit 2).
        let plan = makePlan(anchor: date(2026, 7, 19), type: .weekly)
        plan.weekdayMask = (1 << 0) | (1 << 2)
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 20)), "Monday matches")
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 7, 21)), "Tuesday does not")
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 22)), "Wednesday matches")
    }

    func testWeeklyEmptyMaskFallsBackToAnchorWeekday() {
        // Anchor Sunday, empty mask → recurs on Sundays.
        let plan = makePlan(anchor: date(2026, 7, 19), type: .weekly)
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 26)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 7, 25)))
    }

    func testMonthlyDate() {
        let plan = makePlan(anchor: date(2026, 7, 15), type: .monthlyDate)
        plan.monthlyDay = 15
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 8, 15)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 8, 14)))
    }

    func testMonthlySecondMonday() {
        // Second Monday of August 2026 is the 10th.
        let plan = makePlan(anchor: date(2026, 7, 13), type: .monthlyWeekday)
        plan.monthlyNth = 2
        plan.monthlyWeekday = 1
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 8, 10)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 8, 3)), "first Monday")
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 8, 11)), "a Tuesday")
    }

    func testMonthlyLastFriday() {
        // Last Friday of July 2026 is the 31st.
        let plan = makePlan(anchor: date(2026, 7, 1), type: .monthlyWeekday)
        plan.monthlyNth = -1
        plan.monthlyWeekday = 5
        XCTAssertTrue(PlanRecurrence.occurs(plan, on: date(2026, 7, 31)))
        XCTAssertFalse(PlanRecurrence.occurs(plan, on: date(2026, 7, 24)), "not the last Friday")
    }
}
