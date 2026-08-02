import XCTest

final class ICSRecurrenceTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 1
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func event(
        start: Date,
        rrule: String? = nil,
        exdates: [Date] = []
    ) -> ICSEvent {
        ICSEvent(
            uid: "e", summary: "事件", start: start,
            end: start.addingTimeInterval(3600), isAllDay: false,
            rrule: rrule, exdates: exdates
        )
    }

    private func days(_ dates: [Date]) -> [String] {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "yyyy-MM-dd"
        return dates.map { f.string(from: $0) }
    }

    // MARK: - Parsing

    func testParsesFrequencyAndInterval() {
        let rule = ICSRecurrence.parse("FREQ=WEEKLY;INTERVAL=2", calendar: calendar)
        XCTAssertEqual(rule?.frequency, .weekly)
        XCTAssertEqual(rule?.interval, 2)
    }

    func testIntervalDefaultsToOne() {
        XCTAssertEqual(ICSRecurrence.parse("FREQ=DAILY", calendar: calendar)?.interval, 1)
    }

    func testParsesCountAndUntil() {
        let rule = ICSRecurrence.parse("FREQ=DAILY;COUNT=5", calendar: calendar)
        XCTAssertEqual(rule?.count, 5)
        XCTAssertNotNil(ICSRecurrence.parse("FREQ=DAILY;UNTIL=20260801T000000Z", calendar: calendar)?.until)
    }

    func testParsesByDayWithAndWithoutOrdinals() {
        let rule = ICSRecurrence.parse("FREQ=MONTHLY;BYDAY=2TU,-1FR", calendar: calendar)
        XCTAssertEqual(rule?.byDay.count, 2)
        XCTAssertEqual(rule?.byDay.first, .init(weekday: 3, ordinal: 2))
        XCTAssertEqual(rule?.byDay.last, .init(weekday: 6, ordinal: -1))
        XCTAssertEqual(ICSRecurrence.parseDay("MO"), .init(weekday: 2, ordinal: nil))
    }

    func testRejectsRuleWithoutFrequency() {
        XCTAssertNil(ICSRecurrence.parse("INTERVAL=2", calendar: calendar))
    }

    // MARK: - Non-recurring

    func testPlainEventYieldsItselfWhenInWindow() {
        let e = event(start: date(2026, 7, 15))
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 7, 31), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15"])
    }

    func testPlainEventOutsideTheWindowIsDropped() {
        let e = event(start: date(2026, 1, 1))
        XCTAssertTrue(ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 7, 31), calendar: calendar
        ).isEmpty)
    }

    // MARK: - Daily

    func testDailyExpandsEveryDay() {
        let e = event(start: date(2026, 7, 15), rrule: "FREQ=DAILY")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 15)...date(2026, 7, 18), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-07-16", "2026-07-17", "2026-07-18"])
    }

    func testDailyRespectsInterval() {
        let e = event(start: date(2026, 7, 15), rrule: "FREQ=DAILY;INTERVAL=3")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 15)...date(2026, 7, 24), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-07-18", "2026-07-21", "2026-07-24"])
    }

    func testCountStopsTheSeries() {
        let e = event(start: date(2026, 7, 15), rrule: "FREQ=DAILY;COUNT=3")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 8, 30), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-07-16", "2026-07-17"])
    }

    func testUntilStopsTheSeriesInclusively() {
        let e = event(start: date(2026, 7, 15), rrule: "FREQ=DAILY;UNTIL=20260717T235900Z")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 8, 30), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-07-16", "2026-07-17"])
    }

    func testOccurrencesKeepTheEventsTimeOfDay() {
        let e = event(start: date(2026, 7, 15, 14, 30), rrule: "FREQ=DAILY")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 15)...date(2026, 7, 17), calendar: calendar
        )
        let parts = calendar.dateComponents([.hour, .minute], from: result[1])
        XCTAssertEqual(parts.hour, 14)
        XCTAssertEqual(parts.minute, 30)
    }

    // MARK: - Weekly

    func testWeeklyByDayHitsEachListedWeekday() {
        // 2026-07-15 is a Wednesday.
        let e = event(start: date(2026, 7, 15), rrule: "FREQ=WEEKLY;BYDAY=MO,WE,FR")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 15)...date(2026, 7, 24), calendar: calendar
        )
        XCTAssertEqual(
            days(result),
            ["2026-07-15", "2026-07-17", "2026-07-20", "2026-07-22", "2026-07-24"]
        )
    }

    func testWeeklyWithoutByDayRepeatsOnTheStartWeekday() {
        let e = event(start: date(2026, 7, 15), rrule: "FREQ=WEEKLY")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 15)...date(2026, 8, 5), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-07-22", "2026-07-29", "2026-08-05"])
    }

    // MARK: - Monthly

    func testMonthlyByMonthDay() {
        let e = event(start: date(2026, 7, 15), rrule: "FREQ=MONTHLY;BYMONTHDAY=15")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 10, 1), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-08-15", "2026-09-15"])
    }

    func testMonthlyNthWeekday() {
        // 2nd Tuesday of each month.
        let e = event(start: date(2026, 7, 14), rrule: "FREQ=MONTHLY;BYDAY=2TU")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 9, 30), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-14", "2026-08-11", "2026-09-08"])
    }

    func testMonthlyLastWeekday() {
        let e = event(start: date(2026, 7, 31), rrule: "FREQ=MONTHLY;BYDAY=-1FR")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 9, 30), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-31", "2026-08-28", "2026-09-25"])
    }

    // MARK: - Exceptions and bounds

    func testExdateRemovesThatOccurrence() {
        let e = event(
            start: date(2026, 7, 15),
            rrule: "FREQ=DAILY",
            exdates: [date(2026, 7, 16)]
        )
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 15)...date(2026, 7, 18), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-07-17", "2026-07-18"])
    }

    func testOccurrencesBeforeTheWindowAreNotReturned() {
        let e = event(start: date(2026, 1, 1), rrule: "FREQ=DAILY")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 15)...date(2026, 7, 17), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15", "2026-07-16", "2026-07-17"])
    }

    func testAnEndlessRuleIsCapped() {
        let e = event(start: date(2026, 1, 1), rrule: "FREQ=DAILY")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 1, 1)...date(2036, 1, 1), calendar: calendar
        )
        XCTAssertLessThanOrEqual(result.count, ICSRecurrence.occurrenceLimit)
        XCTAssertGreaterThan(result.count, 0)
    }

    func testUnparseableRuleFallsBackToASingleOccurrence() {
        let e = event(start: date(2026, 7, 15), rrule: "GARBAGE")
        let result = ICSRecurrence.occurrences(
            of: e, window: date(2026, 7, 1)...date(2026, 7, 31), calendar: calendar
        )
        XCTAssertEqual(days(result), ["2026-07-15"], "never silently lose the event")
    }
}
