import XCTest
import SwiftData

final class MonthAverageStatsTests: XCTestCase {
    func testAveragesAcrossEveryDayInMonth() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        let calendar = Calendar.current
        let month = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 7, day: 1)))
        let dayOne = month.addingTimeInterval(9 * 3600)
        let dayThree = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: dayOne))
        let first = TimeEntry(category: category, startTs: dayOne, endTs: dayOne.addingTimeInterval(3600))
        let second = TimeEntry(category: category, startTs: dayThree, endTs: dayThree.addingTimeInterval(3 * 3600))
        context.insert(first)
        context.insert(second)

        let result = MonthAverageStats.calculate(
            monthContaining: month,
            entries: [first, second],
            now: dayThree.addingTimeInterval(4 * 3600),
            calendar: calendar
        )

        XCTAssertEqual(result.recordedDayCount, 31)
        let average = try XCTUnwrap(result.totals[category.id])
        XCTAssertEqual(average, 4 * 3600 * 1000 / 31, accuracy: 1)
    }

    func testEntryCrossingMidnightCountsBothRecordedDaysInOnePass() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let start = try XCTUnwrap(
            calendar.date(from: DateComponents(year: 2026, month: 7, day: 10, hour: 23))
        )
        let end = try XCTUnwrap(calendar.date(byAdding: .hour, value: 2, to: start))
        let entry = TimeEntry(category: category, startTs: start, endTs: end)

        let result = MonthAverageStats.calculate(
            monthContaining: start,
            entries: [entry],
            now: end,
            calendar: calendar
        )

        XCTAssertEqual(result.recordedDayCount, 31)
        let average = try XCTUnwrap(result.totals[category.id])
        XCTAssertEqual(average, 2 * 60 * 60 * 1000 / 31, accuracy: 1)
    }
}
