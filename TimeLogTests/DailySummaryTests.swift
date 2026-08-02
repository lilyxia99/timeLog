import XCTest

final class DailySummaryTests: XCTestCase {
    func testDefaultSummaryTimesAreEightAndTwentyTwoHundred() {
        let suiteName = "DailySummaryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(DailySummaryPreferences.minute(for: .morning, defaults: defaults), 8 * 60)
        XCTAssertEqual(DailySummaryPreferences.minute(for: .evening, defaults: defaults), 22 * 60)
    }

    func testSummaryTimestampUsesConfiguredTimeOnItsOwnDay() {
        let suiteName = "DailySummaryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(7 * 60 + 30, forKey: DailySummaryPreferences.morningMinuteKey)

        let day = Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 22))!
        let summary = DailySummary(date: day, kind: .morning)
        let timestamp = DailySummaryPreferences.timestamp(for: summary, defaults: defaults)
        let components = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: timestamp)

        XCTAssertEqual(components.year, 2026)
        XCTAssertEqual(components.month, 7)
        XCTAssertEqual(components.day, 22)
        XCTAssertEqual(components.hour, 7)
        XCTAssertEqual(components.minute, 30)
    }
}
