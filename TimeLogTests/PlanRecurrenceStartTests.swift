import XCTest

/// A repeating todo must only start repeating from the day it was added —
/// never backwards onto days that came before it.
final class PlanRecurrenceStartTests: XCTestCase {
    private let calendar = Calendar.current

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func plan(_ anchor: Date, _ type: PlanRepeatType, everyN: Int = 2) -> PlanEntry {
        PlanEntry(
            category: nil,
            date: anchor,
            startMin: 540,
            endMin: 600,
            repeatType: type.rawValue,
            everyN: everyN
        )
    }

    func testDailyDoesNotOccurBeforeTheDayItWasAdded() {
        let anchor = day(2026, 7, 15)
        let p = plan(anchor, .daily)
        XCTAssertFalse(PlanRecurrence.occurs(p, on: day(2026, 7, 14)))
        XCTAssertTrue(PlanRecurrence.occurs(p, on: anchor))
        XCTAssertTrue(PlanRecurrence.occurs(p, on: day(2026, 7, 16)))
    }

    func testWeeklyDoesNotOccurBeforeTheDayItWasAdded() {
        let anchor = day(2026, 7, 15)          // a Wednesday
        let p = plan(anchor, .weekly)
        XCTAssertFalse(PlanRecurrence.occurs(p, on: day(2026, 7, 8)))  // previous Wednesday
        XCTAssertTrue(PlanRecurrence.occurs(p, on: anchor))
        XCTAssertTrue(PlanRecurrence.occurs(p, on: day(2026, 7, 22)))  // next Wednesday
    }

    func testMonthlyDateDoesNotOccurBeforeTheDayItWasAdded() {
        let anchor = day(2026, 7, 15)
        let p = PlanEntry(
            category: nil, date: anchor, startMin: 540, endMin: 600,
            repeatType: PlanRepeatType.monthlyDate.rawValue, monthlyDay: 15
        )
        XCTAssertFalse(PlanRecurrence.occurs(p, on: day(2026, 6, 15)))
        XCTAssertTrue(PlanRecurrence.occurs(p, on: anchor))
        XCTAssertTrue(PlanRecurrence.occurs(p, on: day(2026, 8, 15)))
    }

    func testEveryNCountsFromTheDayItWasAdded() {
        let anchor = day(2026, 7, 15)
        let p = plan(anchor, .everyN, everyN: 3)
        XCTAssertFalse(PlanRecurrence.occurs(p, on: day(2026, 7, 12)))
        XCTAssertTrue(PlanRecurrence.occurs(p, on: anchor))
        XCTAssertFalse(PlanRecurrence.occurs(p, on: day(2026, 7, 16)))
        XCTAssertTrue(PlanRecurrence.occurs(p, on: day(2026, 7, 18)))
    }
}
