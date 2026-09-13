import XCTest
import SwiftData

@MainActor
final class GoalReminderServiceTests: XCTestCase {
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        value.firstWeekday = 2
        return value
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone,
            year: year, month: month, day: day, hour: hour, minute: minute
        ))!
    }

    func testDailyMinimumSchedulesAtChosenTimeWhenBelowTarget() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let category = Category(name: "创作", colorHex: "#FF0000", sortOrder: 0)
        let goal = HabitGoal(
            title: "每日创作", categoryID: category.id, kind: .dailyMinimum,
            targetMinutes: 60, warningEnabled: true, warningMinuteOfDay: 20 * 60
        )
        context.insert(category)
        context.insert(goal)
        context.insert(TimeEntry(
            category: category,
            startTs: date(2026, 9, 2, 9),
            endTs: date(2026, 9, 2, 9, 30)
        ))
        try context.save()

        let reminders = GoalReminderService.pendingReminders(
            in: context, now: date(2026, 9, 2, 10), calendar: calendar
        )
        let today = try XCTUnwrap(reminders.first {
            calendar.isDate($0.fireDate, inSameDayAs: date(2026, 9, 2, 0))
        })
        XCTAssertEqual(today.kind, .minimum)
        XCTAssertEqual(today.fireDate, date(2026, 9, 2, 20))
        XCTAssertTrue(today.body.contains("30/60"))
    }

    func testMetDailyMinimumDoesNotScheduleForToday() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let category = Category(name: "创作", colorHex: "#FF0000", sortOrder: 0)
        let goal = HabitGoal(
            title: "每日创作", categoryID: category.id, kind: .dailyMinimum,
            targetMinutes: 60, warningEnabled: true, warningMinuteOfDay: 20 * 60
        )
        context.insert(category)
        context.insert(goal)
        context.insert(TimeEntry(
            category: category,
            startTs: date(2026, 9, 2, 8),
            endTs: date(2026, 9, 2, 9)
        ))
        try context.save()

        let reminders = GoalReminderService.pendingReminders(
            in: context, now: date(2026, 9, 2, 10), calendar: calendar
        )
        XCTAssertFalse(reminders.contains {
            calendar.isDate($0.fireDate, inSameDayAs: date(2026, 9, 2, 0))
        })
    }

    func testDailyMaximumSchedulesAgainstMatchingRunningTimer() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let category = Category(name: "玩手机", colorHex: "#FF0000", sortOrder: 0)
        let goal = HabitGoal(
            title: "少玩手机", categoryID: category.id, kind: .dailyMaximum,
            targetMinutes: 60, warningEnabled: true, warningLeadMinutes: 10
        )
        context.insert(category)
        context.insert(goal)
        context.insert(TimeEntry(category: category, startTs: date(2026, 9, 2, 9, 40)))
        try context.save()

        let now = date(2026, 9, 2, 10)
        let reminders = GoalReminderService.pendingReminders(
            in: context, now: now, calendar: calendar
        )
        let reminder = try XCTUnwrap(reminders.first)
        XCTAssertEqual(reminder.kind, .maximum)
        XCTAssertEqual(reminder.fireDate, date(2026, 9, 2, 10, 30))
    }
}
