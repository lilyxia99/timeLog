import XCTest

final class DayStatsTests: XCTestCase {
    func testClosedEntryCountsFully() {
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let day = Calendar.current.startOfDay(for: .now)
        let entry = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(7200))

        let totals = DayStats.totals(for: day, entries: [entry])
        XCTAssertEqual(totals[cat.id] ?? 0, 3_600_000, accuracy: 1)
    }

    func testRunningEntryCountsToNow() {
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let day = Calendar.current.startOfDay(for: .now)
        let entry = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: nil)

        let totals = DayStats.totals(for: day, entries: [entry], now: day.addingTimeInterval(5400))
        XCTAssertEqual(totals[cat.id] ?? 0, 1_800_000, accuracy: 1)
    }

    func testEntrySpanningMidnightIsClampedToDay() {
        let cat = Category(name: "睡觉", colorHex: "#202F6E", sortOrder: 0)
        let day = Calendar.current.startOfDay(for: .now)
        // 23:00 yesterday → 01:00 today: only 1h falls inside today.
        let entry = TimeEntry(category: cat, startTs: day.addingTimeInterval(-3600), endTs: day.addingTimeInterval(3600))

        let totals = DayStats.totals(for: day, entries: [entry])
        XCTAssertEqual(totals[cat.id] ?? 0, 3_600_000, accuracy: 1)
    }

    func testMultipleEntriesSameCategoryAccumulate() {
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let day = Calendar.current.startOfDay(for: .now)
        let e1 = TimeEntry(category: cat, startTs: day.addingTimeInterval(3600), endTs: day.addingTimeInterval(5400))
        let e2 = TimeEntry(category: cat, startTs: day.addingTimeInterval(7200), endTs: day.addingTimeInterval(9000))

        let totals = DayStats.totals(for: day, entries: [e1, e2])
        XCTAssertEqual(totals[cat.id] ?? 0, 3_600_000, accuracy: 1)
    }
}
