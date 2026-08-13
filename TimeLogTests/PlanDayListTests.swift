import XCTest
import SwiftData

final class PlanDayListTests: XCTestCase {
    private let calendar = Calendar.current

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now))!
    }

    private func dailyPlan(startMin: Int = 9 * 60) -> PlanEntry {
        let plan = PlanEntry(category: nil, date: day(-7), startMin: startMin, endMin: startMin + 60, todo: "每日待办")
        plan.repeatType = PlanRepeatType.daily.rawValue
        return plan
    }

    func testRecurringPlanAppearsOnADayItOccurs() {
        let plan = dailyPlan()

        let listed = PlanDayList.plans(on: day(0), plans: [plan], skipped: [], irregular: [])

        XCTAssertEqual(listed.map(\.id), [plan.id])
    }

    /// The bug behind the widget still showing a todo deleted for today only.
    func testOccurrenceDeletedForTodayIsExcluded() {
        let plan = dailyPlan()
        let skip = PlanSkippedOccurrence(planID: plan.id, date: day(0))

        let listed = PlanDayList.plans(on: day(0), plans: [plan], skipped: [skip], irregular: [])

        XCTAssertTrue(listed.isEmpty)
    }

    func testSkippingOneDayLeavesTheOtherDaysAlone() {
        let plan = dailyPlan()
        let skip = PlanSkippedOccurrence(planID: plan.id, date: day(0))

        let tomorrow = PlanDayList.plans(on: day(1), plans: [plan], skipped: [skip], irregular: [])

        XCTAssertEqual(tomorrow.map(\.id), [plan.id])
    }

    func testASkipForADifferentPlanDoesNotHideThisOne() {
        let plan = dailyPlan()
        let skip = PlanSkippedOccurrence(planID: UUID(), date: day(0))

        let listed = PlanDayList.plans(on: day(0), plans: [plan], skipped: [skip], irregular: [])

        XCTAssertEqual(listed.map(\.id), [plan.id])
    }

    func testIrregularSeriesAppearsOnTheDayItWasRecorded() {
        let series = PlanEntry(category: nil, date: day(-30), startMin: 8 * 60, endMin: 9 * 60, todo: "备课")
        series.repeatType = PlanRepeatType.irregular.rawValue
        let occurrence = IrregularOccurrence(planID: series.id, date: day(0), startMin: 8 * 60, endMin: 9 * 60)

        let onDay = PlanDayList.plans(on: day(0), plans: [series], skipped: [], irregular: [occurrence])
        let otherDay = PlanDayList.plans(on: day(1), plans: [series], skipped: [], irregular: [occurrence])

        XCTAssertEqual(onDay.map(\.id), [series.id])
        XCTAssertTrue(otherDay.isEmpty)
    }

    func testAPlanIsNeverListedTwice() {
        // An irregular series that also matched the scheduled branch would
        // otherwise appear once from each.
        let series = PlanEntry(category: nil, date: day(-30), startMin: 8 * 60, endMin: 9 * 60, todo: "背菜")
        series.repeatType = PlanRepeatType.irregular.rawValue
        let occurrence = IrregularOccurrence(planID: series.id, date: day(0), startMin: 8 * 60, endMin: 9 * 60)

        let listed = PlanDayList.plans(on: day(0), plans: [series], skipped: [], irregular: [occurrence])

        XCTAssertEqual(listed.count, 1)
    }

    func testSortedPlansAreOrderedByStartTime() {
        let late = dailyPlan(startMin: 14 * 60)
        let early = dailyPlan(startMin: 7 * 60)

        let listed = PlanDayList.sortedPlans(on: day(0), plans: [late, early], skipped: [], irregular: [])

        XCTAssertEqual(listed.map(\.startMin), [7 * 60, 14 * 60])
    }
}

@MainActor
final class PlanReminderScheduleTests: XCTestCase {
    private var calendar = Calendar.current

    private func day(_ offset: Int) -> Date {
        calendar.date(byAdding: .day, value: offset, to: calendar.startOfDay(for: .now))!
    }

    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema([Category.self, TimeEntry.self, PlanEntry.self, PlanCompletion.self, Memo.self, DailySummary.self, CalendarSubscription.self, SubscribedTodo.self, PlanScheduleSegment.self, IrregularOccurrence.self, PlanSkippedOccurrence.self, HabitGoal.self, Medal.self]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    func testOnlyPlansWithRemindersEnabledAreScheduled() throws {
        let context = try makeContext()
        let on = PlanEntry(category: nil, date: day(0), startMin: 23 * 60, endMin: 23 * 60 + 30, todo: "要提醒")
        on.reminderEnabled = true
        let off = PlanEntry(category: nil, date: day(0), startMin: 23 * 60, endMin: 23 * 60 + 30, todo: "不提醒")
        context.insert(on)
        context.insert(off)

        let reminders = PlanReminderService.pendingReminders(in: context, now: day(0))

        XCTAssertEqual(reminders.map(\.body), ["要提醒"])
    }

    func testSkippedOccurrenceIsNotScheduled() throws {
        let context = try makeContext()
        let plan = PlanEntry(category: nil, date: day(0), startMin: 23 * 60, endMin: 23 * 60 + 30, todo: "每日")
        plan.reminderEnabled = true
        plan.repeatType = PlanRepeatType.daily.rawValue
        context.insert(plan)
        context.insert(PlanSkippedOccurrence(planID: plan.id, date: day(0)))

        let reminders = PlanReminderService.pendingReminders(in: context, now: day(0))

        // Today is skipped, so the first reminder must be a later day.
        XCTAssertFalse(reminders.contains { calendar.isDate($0.fireDate, inSameDayAs: day(0)) })
    }

    func testRemindersAreOrderedSoonestFirst() throws {
        let context = try makeContext()
        let late = PlanEntry(category: nil, date: day(1), startMin: 20 * 60, endMin: 21 * 60, todo: "晚")
        late.reminderEnabled = true
        let early = PlanEntry(category: nil, date: day(1), startMin: 8 * 60, endMin: 9 * 60, todo: "早")
        early.reminderEnabled = true
        context.insert(late)
        context.insert(early)

        let reminders = PlanReminderService.pendingReminders(in: context, now: day(0))

        XCTAssertEqual(reminders.map(\.body), ["早", "晚"])
    }
}
