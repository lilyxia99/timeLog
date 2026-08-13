import XCTest

final class MedalServiceTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func entry(_ category: Category, on day: Date, minutes: Int) -> TimeEntry {
        let start = day.addingTimeInterval(9 * 3600)
        return TimeEntry(category: category, startTs: start, endTs: start.addingTimeInterval(Double(minutes) * 60))
    }

    /// A goal met on 8/9 and 8/10, missed on 8/11.
    private func fixture() -> (goal: HabitGoal, entries: [TimeEntry], today: Date) {
        let category = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let goal = HabitGoal(title: "每天写作", categoryID: category.id, kind: .dailyMinimum, targetMinutes: 60)
        let entries = [
            entry(category, on: day(2026, 8, 9), minutes: 60),
            entry(category, on: day(2026, 8, 10), minutes: 90),
            entry(category, on: day(2026, 8, 11), minutes: 10)
        ]
        return (goal, entries, day(2026, 8, 11))
    }

    func testStreakMedalCountsTheTrailingRun() {
        let (goal, entries, today) = fixture()
        let medal = Medal(goalID: goal.id, title: "连续三天", requirement: .streak, amount: 3)

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: today, entries: entries, calendar: calendar
        )

        // 8/11 was missed, so the trailing streak is 0.
        XCTAssertEqual(progress.current, 0)
        XCTAssertFalse(progress.earned)
    }

    func testStreakMedalIsEarnedWhenTheRunReachesTheTarget() {
        let (goal, entries, _) = fixture()
        let medal = Medal(goalID: goal.id, title: "连续两天", requirement: .streak, amount: 2)

        // Ending on 8/10, the run 8/9–8/10 is unbroken.
        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: day(2026, 8, 10), entries: entries, calendar: calendar
        )

        XCTAssertEqual(progress.current, 2)
        XCTAssertTrue(progress.earned)
    }

    func testTotalMetMedalCountsEveryMetPeriod() {
        let (goal, entries, today) = fixture()
        let medal = Medal(goalID: goal.id, title: "累计两天", requirement: .totalMet, amount: 2)

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: today, entries: entries, calendar: calendar
        )

        XCTAssertEqual(progress.current, 2)
        XCTAssertTrue(progress.earned)
    }

    func testTotalAmountMedalSumsRecordedMinutes() {
        let (goal, entries, today) = fixture()
        let medal = Medal(goalID: goal.id, title: "累计 160 分", requirement: .totalAmount, amount: 160)

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: today, entries: entries, calendar: calendar
        )

        XCTAssertEqual(progress.current, 160)
        XCTAssertTrue(progress.earned)
    }

    func testProgressFractionIsCappedAtOne() {
        let (goal, entries, today) = fixture()
        let medal = Medal(goalID: goal.id, title: "累计 10 分", requirement: .totalAmount, amount: 10)

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: today, entries: entries, calendar: calendar
        )

        XCTAssertEqual(progress.fraction, 1)
        XCTAssertEqual(progress.text, "10/10")
    }

    func testMedalsAreListedInSortOrderThenCreationOrder() {
        let goalID = UUID()
        let older = Medal(goalID: goalID, title: "旧", createdAt: day(2026, 8, 1), sortOrder: 1)
        let newer = Medal(goalID: goalID, title: "新", createdAt: day(2026, 8, 5), sortOrder: 1)
        let first = Medal(goalID: goalID, title: "最前", createdAt: day(2026, 8, 9), sortOrder: 0)
        let other = Medal(goalID: UUID(), title: "别的目标", sortOrder: 0)
        let goal = HabitGoal(title: "目标", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 60)
        goal.id = goalID

        let listed = MedalService.medals(for: goal, in: [newer, other, older, first])

        XCTAssertEqual(listed.map(\.title), ["最前", "旧", "新"])
    }

    func testEarnedStampIsSetOnceAndClearedIfHistoryGoesAway() {
        let (goal, entries, today) = fixture()
        let medal = Medal(goalID: goal.id, title: "累计两天", requirement: .totalMet, amount: 2)
        let now = today.addingTimeInterval(3600)

        XCTAssertTrue(MedalService.refreshEarnedStamps(
            medals: [medal], goals: [goal], now: now, entries: entries, calendar: calendar
        ))
        XCTAssertEqual(medal.earnedAt, now)

        // Running again changes nothing — the stamp is not moved forward.
        XCTAssertFalse(MedalService.refreshEarnedStamps(
            medals: [medal], goals: [goal], now: now.addingTimeInterval(60), entries: entries, calendar: calendar
        ))
        XCTAssertEqual(medal.earnedAt, now)

        // The recorded time is deleted, so the medal is no longer earned.
        XCTAssertTrue(MedalService.refreshEarnedStamps(
            medals: [medal], goals: [goal], now: now, entries: [], calendar: calendar
        ))
        XCTAssertNil(medal.earnedAt)
    }

    func testRecentlyEarnedPutsTheNewestFirstAndSkipsUnearned() {
        let goalID = UUID()
        let old = Medal(goalID: goalID, title: "旧", earnedAt: day(2026, 8, 1))
        let new = Medal(goalID: goalID, title: "新", earnedAt: day(2026, 8, 9))
        let unearned = Medal(goalID: goalID, title: "还没拿到")

        XCTAssertEqual(
            MedalService.recentlyEarned([old, unearned, new]).map(\.title),
            ["新", "旧"]
        )
    }

    func testNextUpPicksTheClosestUnearnedMedal() {
        let (goal, entries, today) = fixture()
        let far = Medal(goalID: goal.id, title: "累计 1000 分", requirement: .totalAmount, amount: 1_000)
        let close = Medal(goalID: goal.id, title: "累计 200 分", requirement: .totalAmount, amount: 200)
        let done = Medal(goalID: goal.id, title: "累计 10 分", requirement: .totalAmount, amount: 10)

        let next = MedalService.nextUp(
            medals: [far, done, close], goals: [goal], now: today, entries: entries, calendar: calendar
        )

        XCTAssertEqual(next?.medal.title, "累计 200 分")
        XCTAssertEqual(next?.progress.current, 160)
    }

    func testNextUpIsNilWhenEverythingIsEarned() {
        let (goal, entries, today) = fixture()
        let done = Medal(goalID: goal.id, title: "累计 10 分", requirement: .totalAmount, amount: 10)

        XCTAssertNil(MedalService.nextUp(
            medals: [done], goals: [goal], now: today, entries: entries, calendar: calendar
        ))
    }
}

final class MedalWindowTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d))!
    }

    private func entry(_ category: Category, on day: Date, minutes: Int) -> TimeEntry {
        let start = day.addingTimeInterval(9 * 3600)
        return TimeEntry(category: category, startTs: start, endTs: start.addingTimeInterval(Double(minutes) * 60))
    }

    /// A 30-minute-a-day goal, with one standout day of 70 minutes.
    private func fixture() -> (goal: HabitGoal, entries: [TimeEntry], today: Date) {
        let category = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let goal = HabitGoal(title: "每天写作", categoryID: category.id, kind: .dailyMinimum, targetMinutes: 30)
        let entries = [
            entry(category, on: day(2026, 8, 10), minutes: 30),
            entry(category, on: day(2026, 8, 11), minutes: 70),
            entry(category, on: day(2026, 8, 12), minutes: 30)
        ]
        return (goal, entries, day(2026, 8, 12))
    }

    func testSingleDayAmountMedalIsEarnedByOneStandoutDay() {
        let (goal, entries, today) = fixture()
        let medal = Medal(
            goalID: goal.id, title: "一天一小时",
            requirement: .totalAmount, window: .day, amount: 60
        )

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: today, entries: entries, calendar: calendar
        )

        // The best single day is 70, not the 130-minute running total.
        XCTAssertEqual(progress.current, 70)
        XCTAssertTrue(progress.earned)
    }

    func testSingleDayAmountIsNotSatisfiedBySpreadingItOut() {
        let category = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let goal = HabitGoal(title: "每天写作", categoryID: category.id, kind: .dailyMinimum, targetMinutes: 30)
        let entries = [
            entry(category, on: day(2026, 8, 10), minutes: 30),
            entry(category, on: day(2026, 8, 11), minutes: 30),
            entry(category, on: day(2026, 8, 12), minutes: 30)
        ]
        let medal = Medal(
            goalID: goal.id, title: "一天一小时",
            requirement: .totalAmount, window: .day, amount: 60
        )

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: day(2026, 8, 12), entries: entries, calendar: calendar
        )

        XCTAssertEqual(progress.current, 30)
        XCTAssertFalse(progress.earned)
    }

    func testAllTimeAmountStillSumsTheWholeHistory() {
        let (goal, entries, today) = fixture()
        let medal = Medal(
            goalID: goal.id, title: "累计",
            requirement: .totalAmount, window: .allTime, amount: 130
        )

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: today, entries: entries, calendar: calendar
        )

        XCTAssertEqual(progress.current, 130)
        XCTAssertTrue(progress.earned)
    }

    func testWeeklyMetCountLooksWithinASingleWeek() {
        let category = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let goal = HabitGoal(title: "每天写作", categoryID: category.id, kind: .dailyMinimum, targetMinutes: 30)
        // Two days in the week of 8/10, one day in the week of 8/17.
        let entries = [
            entry(category, on: day(2026, 8, 10), minutes: 30),
            entry(category, on: day(2026, 8, 11), minutes: 30),
            entry(category, on: day(2026, 8, 18), minutes: 30)
        ]
        let medal = Medal(
            goalID: goal.id, title: "一周三天",
            requirement: .totalMet, window: .week, amount: 3
        )

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: day(2026, 8, 20), entries: entries, calendar: calendar
        )

        // Best week reached 2, even though 3 days were met overall.
        XCTAssertEqual(progress.current, 2)
        XCTAssertFalse(progress.earned)
    }

    func testStreakIgnoresAnyWindowThatWasStored() {
        let (goal, entries, today) = fixture()
        let medal = Medal(
            goalID: goal.id, title: "连续三天",
            requirement: .streak, window: .day, amount: 3
        )

        XCTAssertEqual(medal.window, .allTime)

        let progress = MedalService.progress(
            for: medal, goal: goal, endingAt: today, entries: entries, calendar: calendar
        )

        XCTAssertEqual(progress.current, 3)
        XCTAssertTrue(progress.earned)
    }

    func testMedalsSavedBeforeWindowsExistedCountAsAllTime() {
        let goal = HabitGoal(title: "目标", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 30)
        let medal = Medal(goalID: goal.id, title: "旧奖章", requirement: .totalAmount, amount: 100)

        XCTAssertEqual(medal.windowRaw, "")
        XCTAssertEqual(medal.window, .allTime)
    }
}

final class MedalOptionsTests: XCTestCase {
    private func dailyGoal() -> HabitGoal {
        HabitGoal(title: "每天写作", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 30)
    }

    private func weeklyCountGoal() -> HabitGoal {
        HabitGoal(
            title: "每周两次", categoryID: UUID(), kind: .monthlyCompletionCount,
            targetMinutes: 2, completionPeriod: .week
        )
    }

    private func monthlyGoal() -> HabitGoal {
        HabitGoal(title: "每月阅读", categoryID: UUID(), kind: .monthlyTotal, targetMinutes: 600)
    }

    /// The combination the user hit: "单日达成天数" can only be 0 or 1.
    func testDailyGoalCannotCountMetPeriodsWithinOneDay() {
        let windows = MedalOptions.windows(for: dailyGoal(), requirement: .totalMet)

        XCTAssertFalse(windows.contains(.day))
        XCTAssertTrue(windows.contains(.week))
        XCTAssertTrue(windows.contains(.month))
        XCTAssertTrue(windows.contains(.allTime))
    }

    func testDailyGoalCanMeasureAnAmountWithinOneDay() {
        let windows = MedalOptions.windows(for: dailyGoal(), requirement: .totalAmount)

        XCTAssertTrue(windows.contains(.day))
    }

    func testWindowsSmallerThanTheGoalsOwnPeriodAreNotOffered() {
        let weekly = MedalOptions.windows(for: weeklyCountGoal(), requirement: .totalAmount)
        XCTAssertFalse(weekly.contains(.day))
        XCTAssertTrue(weekly.contains(.week))

        let monthly = MedalOptions.windows(for: monthlyGoal(), requirement: .totalAmount)
        XCTAssertFalse(monthly.contains(.day))
        XCTAssertFalse(monthly.contains(.week))
        XCTAssertTrue(monthly.contains(.month))
    }

    func testAMonthlyGoalCannotCountMetPeriodsAtAllExceptAllTime() {
        let windows = MedalOptions.windows(for: monthlyGoal(), requirement: .totalMet)

        XCTAssertEqual(windows, [.allTime])
    }

    func testStreakHasNoWindowToChoose() {
        XCTAssertEqual(MedalOptions.windows(for: dailyGoal(), requirement: .streak), [.allTime])
    }

    func testASingleDayWindowOffersOnlyTheAmountRequirement() {
        let requirements = MedalOptions.requirements(for: dailyGoal(), window: .day)

        XCTAssertEqual(requirements, [.totalAmount])
    }

    func testAWeekWindowOffersBothCountAndAmount() {
        let requirements = MedalOptions.requirements(for: dailyGoal(), window: .week)

        XCTAssertTrue(requirements.contains(.totalMet))
        XCTAssertTrue(requirements.contains(.totalAmount))
    }

    func testAnInvalidWindowFallsBackToTheSmallestMeaningfulOne() {
        let resolved = MedalOptions.resolvedWindow(.day, for: dailyGoal(), requirement: .totalMet)

        XCTAssertEqual(resolved, .week)
    }

    func testAValidWindowIsLeftAlone() {
        let resolved = MedalOptions.resolvedWindow(.month, for: dailyGoal(), requirement: .totalMet)

        XCTAssertEqual(resolved, .month)
    }

    func testStreakAlwaysResolvesToAllTime() {
        let resolved = MedalOptions.resolvedWindow(.week, for: dailyGoal(), requirement: .streak)

        XCTAssertEqual(resolved, .allTime)
    }
}

final class MedalOptionsWindowFirstTests: XCTestCase {
    private func dailyGoal() -> HabitGoal {
        HabitGoal(title: "每天写作", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 30)
    }

    /// The case the user asked for: a 30-minute-a-day goal, rewarded for
    /// beating it in one day.
    func testASingleDayCanBeMeasuredInMinutes() {
        let goal = dailyGoal()
        XCTAssertTrue(MedalOptions.requirements(for: goal, window: .day).contains(.totalAmount))
    }

    func testAWeekOffersBothMinutesAndMetDays() {
        let goal = dailyGoal()
        let requirements = MedalOptions.requirements(for: goal, window: .week)

        XCTAssertTrue(requirements.contains(.totalAmount), "一周内也应该能按时长算")
        XCTAssertTrue(requirements.contains(.totalMet), "一周内也应该能按达成天数算")
    }

    func testAMonthOffersBothToo() {
        let goal = dailyGoal()
        let requirements = MedalOptions.requirements(for: goal, window: .month)

        XCTAssertTrue(requirements.contains(.totalAmount))
        XCTAssertTrue(requirements.contains(.totalMet))
    }

    func testStreakIsOnlyOfferedForAllTime() {
        let goal = dailyGoal()

        XCTAssertTrue(MedalOptions.requirements(for: goal, window: .allTime).contains(.streak))
        XCTAssertFalse(MedalOptions.requirements(for: goal, window: .day).contains(.streak))
        XCTAssertFalse(MedalOptions.requirements(for: goal, window: .week).contains(.streak))
    }
}
