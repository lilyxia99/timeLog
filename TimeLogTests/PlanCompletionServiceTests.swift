import XCTest
import SwiftData

final class PlanCompletionServiceTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    @MainActor
    func testRecurringCompletionOnlyCompletesOneDay() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let plan = PlanEntry(
            category: nil,
            date: date(2026, 7, 20),
            startMin: 540,
            endMin: 600,
            todo: "每天写作",
            repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(plan)

        PlanCompletionService.setDone(
            true,
            for: plan,
            on: date(2026, 7, 22),
            completions: [],
            in: context,
            calendar: calendar
        )
        let completions = try context.fetch(FetchDescriptor<PlanCompletion>())

        XCTAssertEqual(completions.count, 1)
        XCTAssertEqual(completions.first?.planID, plan.id)
        XCTAssertTrue(calendar.isDate(completions[0].date, inSameDayAs: date(2026, 7, 22)))

        XCTAssertTrue(PlanCompletionService.isDone(
            plan,
            on: date(2026, 7, 22),
            completions: completions,
            calendar: calendar
        ))
        XCTAssertFalse(PlanCompletionService.isDone(
            plan,
            on: date(2026, 7, 23),
            completions: completions,
            calendar: calendar
        ))
        XCTAssertFalse(plan.done)
    }

    @MainActor
    func testAllViewAdvancesToNextOccurrenceOnlyAfterTodayIsCompleted() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let today = date(2026, 7, 22)
        let plan = PlanEntry(
            category: nil,
            date: date(2026, 7, 20),
            startMin: 540,
            endMin: 600,
            repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(plan)

        XCTAssertTrue(calendar.isDate(
            PlanCompletionService.activeOccurrenceDay(
                for: plan,
                today: today,
                completions: [],
                calendar: calendar
            ),
            inSameDayAs: today
        ))

        PlanCompletionService.setDone(
            true,
            for: plan,
            on: today,
            completions: [],
            in: context,
            calendar: calendar
        )
        let completions = try context.fetch(FetchDescriptor<PlanCompletion>())
        let active = PlanCompletionService.activeOccurrenceDay(
            for: plan,
            today: today,
            completions: completions,
            calendar: calendar
        )

        XCTAssertTrue(calendar.isDate(active, inSameDayAs: date(2026, 7, 23)))
    }

    @MainActor
    func testRecurringCompletionCanBeToggledBackToIncompleteForOneDay() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let selectedDay = date(2026, 7, 22)
        let plan = PlanEntry(
            category: nil,
            date: date(2026, 7, 20),
            startMin: 540,
            endMin: 600,
            todo: "每天写作",
            repeatType: PlanRepeatType.daily.rawValue
        )
        context.insert(plan)

        PlanCompletionService.setDone(
            true,
            for: plan,
            on: selectedDay,
            completions: [],
            in: context,
            calendar: calendar
        )
        var completions = try context.fetch(FetchDescriptor<PlanCompletion>())
        XCTAssertTrue(PlanCompletionService.isDone(
            plan,
            on: selectedDay,
            completions: completions,
            calendar: calendar
        ))

        PlanCompletionService.setDone(
            false,
            for: plan,
            on: selectedDay,
            completions: completions,
            in: context,
            calendar: calendar
        )
        completions = try context.fetch(FetchDescriptor<PlanCompletion>())

        XCTAssertFalse(PlanCompletionService.isDone(
            plan,
            on: selectedDay,
            completions: completions,
            calendar: calendar
        ))
        XCTAssertTrue(completions.isEmpty)
    }

    func testLinkingCandidatesStayOnTheSelectedCalendarDay() {
        let selected = date(2026, 7, 22)
        let todayPlan = PlanEntry(category: nil, date: selected, startMin: 600, endMin: 660)
        let otherPlan = PlanEntry(category: nil, date: date(2026, 7, 23), startMin: 600, endMin: 660)
        let plans = PlanDurationStats.availablePlans(
            on: selected,
            plans: [otherPlan, todayPlan],
            calendar: calendar
        )
        XCTAssertEqual(plans.map(\.id), [todayPlan.id])

        let crossingMidnight = TimeEntry(
            category: nil,
            startTs: date(2026, 7, 21, hour: 23),
            endTs: date(2026, 7, 22, hour: 1)
        )
        let otherEntry = TimeEntry(
            category: nil,
            startTs: date(2026, 7, 23, hour: 9),
            endTs: date(2026, 7, 23, hour: 10)
        )
        let entries = PlanDurationStats.availableEntries(
            on: selected,
            entries: [otherEntry, crossingMidnight],
            calendar: calendar,
            now: date(2026, 7, 22, hour: 12)
        )
        XCTAssertEqual(entries.map(\.id), [crossingMidnight.id])
    }
}
