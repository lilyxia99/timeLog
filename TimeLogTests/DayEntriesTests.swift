import XCTest

final class DayEntriesTests: XCTestCase {
    func testEmptyDayProducesNoRows() {
        let day = Calendar.current.startOfDay(for: .now)
        XCTAssertTrue(DayEntries.rows(for: day, entries: []).isEmpty)
    }

    func testGapBeforeFirstEntryIsIncluded() {
        let day = Calendar.current.startOfDay(for: .now)
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let entry = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200))

        let rows = DayEntries.rows(for: day, entries: [entry])
        guard case .gap(let start, let end) = rows.first else {
            return XCTFail("expected leading gap, got \(String(describing: rows.first))")
        }
        XCTAssertEqual(start, day)
        XCTAssertEqual(end, day.addingTimeInterval(3600))
    }

    func testGapBetweenTwoEntriesIsIncluded() {
        let day = Calendar.current.startOfDay(for: .now)
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let e1 = TimeEntry(category: cat, startTs: day, endTs: day.addingTimeInterval(3600))
        let e2 = TimeEntry(category: cat, startTs: day.addingTimeInterval(7200), endTs: day.addingTimeInterval(10800))

        let rows = DayEntries.rows(for: day, entries: [e1, e2], now: e2.endTs!)
        XCTAssertEqual(rows.count, 3) // entry, gap, entry
        guard case .gap = rows[1] else { return XCTFail("expected gap in the middle") }
    }

    func testRunningEntryProducesNoTrailingGap() {
        let day = Calendar.current.startOfDay(for: .now)
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let running = TimeEntry(category: cat, startTs: day, endTs: nil)

        let rows = DayEntries.rows(for: day, entries: [running], now: day.addingTimeInterval(600))
        XCTAssertEqual(rows.count, 1)
        guard case .entry(let e) = rows[0] else { return XCTFail("expected single running entry row") }
        XCTAssertTrue(e.isRunning)
    }
}
