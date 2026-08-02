import XCTest

final class NoteFeedTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func at(_ d: Int, _ h: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: d, hour: h))!
    }

    private func day(_ d: Int) -> Date { calendar.startOfDay(for: at(d)) }

    private func note(_ index: Int, _ d: Int, _ h: Int = 9, text: String = "内容", subtitle: String = "") -> NoteFeed.Note {
        .init(index: index, timestamp: at(d, h), text: text, subtitle: subtitle)
    }

    // MARK: - Day windows

    func testDayWindowCountsBackwardsAndIncludesTheAnchor() {
        let days = NoteFeed.days(endingAt: at(15), count: 3, calendar: calendar)
        XCTAssertEqual(days, [day(15), day(14), day(13)])
    }

    func testDayWindowIsNeverEmpty() {
        XCTAssertEqual(NoteFeed.days(endingAt: at(15), count: 0, calendar: calendar).count, 1)
    }

    // MARK: - Grouping

    func testNotesAreGroupedUnderTheirDayHeader() {
        let items = NoteFeed.items(
            notes: [note(0, 15, 9), note(1, 15, 11), note(2, 14, 10)],
            days: [day(15), day(14)],
            ascending: false,
            calendar: calendar
        )
        guard case .dayHeader(let first) = items.first else { return XCTFail("expected a header first") }
        XCTAssertEqual(first, day(15), "newest day leads when descending")
        XCTAssertEqual(items.filter { if case .dayHeader = $0 { return true }; return false }.count, 2)
    }

    func testAscendingPutsOldestDayAndOldestNoteFirst() {
        let items = NoteFeed.items(
            notes: [note(0, 15, 11), note(1, 15, 9), note(2, 14)],
            days: [day(15), day(14)],
            ascending: true,
            calendar: calendar
        )
        guard case .dayHeader(let first) = items.first else { return XCTFail("expected a header") }
        XCTAssertEqual(first, day(14))
        // Within 7/15 the 09:00 note precedes the 11:00 one.
        let indexes = items.compactMap { item -> Int? in
            if case .note(let index, _, _) = item { return index }
            return nil
        }
        XCTAssertEqual(indexes, [2, 1, 0])
    }

    func testDescendingPutsNewestNoteFirstWithinADay() {
        let items = NoteFeed.items(
            notes: [note(0, 15, 9), note(1, 15, 17)],
            days: [day(15)],
            ascending: false,
            calendar: calendar
        )
        let indexes = items.compactMap { item -> Int? in
            if case .note(let index, _, _) = item { return index }
            return nil
        }
        XCTAssertEqual(indexes, [1, 0])
    }

    func testDaysOutsideTheWindowAreExcluded() {
        let items = NoteFeed.items(
            notes: [note(0, 15), note(1, 10)],
            days: [day(15)],
            ascending: false,
            calendar: calendar
        )
        XCTAssertEqual(items.count, 2, "only 7/15's header and its one note")
    }

    func testDaysWithNoNotesGetNoHeader() {
        let items = NoteFeed.items(
            notes: [note(0, 15)],
            days: [day(15), day(14), day(13)],
            ascending: false,
            calendar: calendar
        )
        XCTAssertEqual(items.filter { if case .dayHeader = $0 { return true }; return false }.count, 1)
    }

    // MARK: - Search

    func testEmptyQueryMatchesEverything() {
        XCTAssertTrue(NoteFeed.matches(note(0, 15, text: "任何内容"), query: ""))
        XCTAssertTrue(NoteFeed.matches(note(0, 15, text: "任何内容"), query: "   "))
    }

    func testSearchIsCaseInsensitive() {
        XCTAssertTrue(NoteFeed.matches(note(0, 15, text: "Weekly Report"), query: "weekly"))
    }

    func testSearchAlsoLooksAtTheSubtitle() {
        XCTAssertTrue(NoteFeed.matches(note(0, 15, text: "开会", subtitle: "工作要务"), query: "工作"))
    }

    func testNonMatchingNoteIsRejected() {
        XCTAssertFalse(NoteFeed.matches(note(0, 15, text: "开会"), query: "健身"))
    }

    func testSearchFiltersTheFeedAndDropsEmptyDays() {
        let items = NoteFeed.items(
            notes: [note(0, 15, text: "写周报"), note(1, 14, text: "健身")],
            days: [day(15), day(14)],
            ascending: false,
            query: "周报",
            calendar: calendar
        )
        XCTAssertEqual(items.count, 2, "only 7/15 survives, with its header")
        guard case .dayHeader(let header) = items.first else { return XCTFail("expected a header") }
        XCTAssertEqual(header, day(15))
    }

    func testSearchWithNoMatchesYieldsNothing() {
        let items = NoteFeed.items(
            notes: [note(0, 15, text: "写周报")],
            days: [day(15)],
            ascending: false,
            query: "不存在",
            calendar: calendar
        )
        XCTAssertTrue(items.isEmpty)
    }
}
