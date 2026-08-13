import XCTest

final class HabitGoalTrendTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func entry(_ category: Category, on day: Date, minutes: Int, atHour hour: Int = 9) -> TimeEntry {
        let start = day.addingTimeInterval(Double(hour) * 3600)
        return TimeEntry(category: category, startTs: start, endTs: start.addingTimeInterval(Double(minutes) * 60))
    }

    func testDailyGoalProducesOnePointPerDayOldestFirst() {
        let category = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let goal = HabitGoal(title: "每天写作", categoryID: category.id, kind: .dailyMinimum, targetMinutes: 60)
        let today = day(2026, 8, 11)
        let entries = [
            entry(category, on: day(2026, 8, 9), minutes: 30),
            entry(category, on: day(2026, 8, 10), minutes: 90),
            entry(category, on: today, minutes: 60)
        ]

        let points = HabitGoalTrend.series(
            for: goal, endingAt: today, buckets: 3, entries: entries, calendar: calendar
        )

        XCTAssertEqual(points.map(\.start), [day(2026, 8, 9), day(2026, 8, 10), today])
        XCTAssertEqual(points.map(\.value), [30, 90, 60])
        XCTAssertEqual(points.map(\.met), [false, true, true])
    }

    func testDailyMaximumIsMetWhenUnderTarget() {
        let category = Category(name: "刷手机", colorHex: "#8B8F97", sortOrder: 0)
        let goal = HabitGoal(title: "少刷手机", categoryID: category.id, kind: .dailyMaximum, targetMinutes: 60)
        let today = day(2026, 8, 11)
        let entries = [entry(category, on: today, minutes: 20)]

        let points = HabitGoalTrend.series(
            for: goal, endingAt: today, buckets: 1, entries: entries, calendar: calendar
        )

        XCTAssertEqual(points.map(\.met), [true])
    }

    func testWeeklyDayGoalSkipsInactiveDays() {
        let category = Category(name: "健身", colorHex: "#3AA76D", sortOrder: 0)
        // Monday and Wednesday only.
        let goal = HabitGoal(
            title: "周一周三健身", categoryID: category.id,
            kind: .weeklyDayMinimum, targetMinutes: 30, weekdayMask: 0b000_0101
        )
        // 2026-08-11 is a Tuesday, so the window Mon 10 → Fri 14 keeps Mon/Wed.
        let points = HabitGoalTrend.series(
            for: goal, endingAt: day(2026, 8, 14), buckets: 5, entries: [], calendar: calendar
        )

        XCTAssertEqual(points.map(\.start), [day(2026, 8, 10), day(2026, 8, 12)])
    }

    func testMonthlyGoalBucketsByMonth() {
        let category = Category(name: "阅读", colorHex: "#4C6EF5", sortOrder: 0)
        let goal = HabitGoal(title: "每月阅读", categoryID: category.id, kind: .monthlyTotal, targetMinutes: 100)
        let entries = [
            entry(category, on: day(2026, 7, 3), minutes: 60),
            entry(category, on: day(2026, 7, 20), minutes: 60),
            entry(category, on: day(2026, 8, 2), minutes: 45)
        ]

        let points = HabitGoalTrend.series(
            for: goal, endingAt: day(2026, 8, 11), buckets: 2, entries: entries, calendar: calendar
        )

        XCTAssertEqual(points.map(\.start), [day(2026, 7, 1), day(2026, 8, 1)])
        XCTAssertEqual(points.map(\.value), [120, 45])
        XCTAssertEqual(points.map(\.met), [true, false])
    }

    func testGranularityFollowsCompletionPeriodForCountGoals() {
        let goal = HabitGoal(
            title: "每周两次", categoryID: UUID(), kind: .monthlyCompletionCount,
            targetMinutes: 2, completionPeriod: .week
        )
        XCTAssertEqual(HabitGoalTrend.granularity(for: goal), .week)
        XCTAssertTrue(HabitGoalTrend.countsCompletions(goal))
    }

    func testBucketsBeforeStartDateAreDropped() {
        // `HabitGoal` normalises its start date with `Calendar.current`, so the
        // window has to be read in that same calendar for the two to line up.
        let local = Calendar.current
        let today = local.startOfDay(for: .now)
        let start = local.date(byAdding: .day, value: -1, to: today)!
        let category = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let goal = HabitGoal(
            title: "从昨天开始", categoryID: category.id, kind: .dailyMinimum,
            targetMinutes: 30, startDate: start
        )

        let points = HabitGoalTrend.series(
            for: goal, endingAt: today, buckets: 5, entries: [], calendar: local
        )

        XCTAssertEqual(points.map(\.start), [start, today])
    }

    func testSummaryReportsAverageBestAndTrailingStreak() {
        let points = [
            HabitGoalTrend.Point(start: day(2026, 8, 9), value: 30, target: 60, met: false),
            HabitGoalTrend.Point(start: day(2026, 8, 10), value: 90, target: 60, met: true),
            HabitGoalTrend.Point(start: day(2026, 8, 11), value: 60, target: 60, met: true)
        ]

        let summary = HabitGoalTrend.summary(points)

        XCTAssertEqual(summary.average, 60)
        XCTAssertEqual(summary.best, 90)
        XCTAssertEqual(summary.metCount, 2)
        XCTAssertEqual(summary.total, 3)
        XCTAssertEqual(summary.streak, 2)
    }

    func testSummaryOfEmptySeriesIsZeroed() {
        let summary = HabitGoalTrend.summary([])
        XCTAssertEqual(summary, HabitGoalTrend.Summary(average: 0, best: 0, metCount: 0, total: 0, streak: 0))
    }
}
