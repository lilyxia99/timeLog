import XCTest
import SwiftData

final class CalendarSubscriptionServiceTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func event(
        uid: String,
        summary: String = "事件",
        start: Date,
        end: Date? = nil,
        allDay: Bool = false,
        recurrenceID: String? = nil
    ) -> ICSEvent {
        ICSEvent(
            uid: uid, summary: summary, start: start, end: end,
            isAllDay: allDay, recurrenceID: recurrenceID
        )
    }

    private func stored(
        _ id: UUID,
        uid: String,
        day: Date,
        title: String = "事件",
        startMin: Int = 540,
        endMin: Int = 600
    ) -> CalendarSubscriptionService.StoredKey {
        .init(
            id: id,
            uid: uid,
            dayKey: PlanCompletion.dayKey(for: day, calendar: calendar),
            title: title,
            startMin: startMin,
            endMin: endMin
        )
    }

    // MARK: - URL normalizing

    func testWebcalBecomesHTTPS() {
        XCTAssertEqual(
            CalendarSubscriptionService.normalizedURL("webcal://example.com/a.ics")?.absoluteString,
            "https://example.com/a.ics"
        )
    }

    func testBareHostGetsHTTPS() {
        XCTAssertEqual(
            CalendarSubscriptionService.normalizedURL("example.com/a.ics")?.absoluteString,
            "https://example.com/a.ics"
        )
    }

    func testHTTPSIsLeftAlone() {
        XCTAssertEqual(
            CalendarSubscriptionService.normalizedURL(" https://example.com/a.ics ")?.absoluteString,
            "https://example.com/a.ics"
        )
    }

    func testEmptyURLIsRejected() {
        XCTAssertNil(CalendarSubscriptionService.normalizedURL("   "))
    }

    // MARK: - Minute spans

    func testAllDayEventFillsTheDay() {
        let span = CalendarSubscriptionService.minutes(
            for: event(uid: "a", start: date(2026, 7, 15), allDay: true),
            calendar: calendar
        )
        XCTAssertEqual(span.startMin, 0)
        XCTAssertEqual(span.endMin, 1440)
    }

    func testTimedEventUsesItsOwnSpan() {
        let span = CalendarSubscriptionService.minutes(
            for: event(uid: "a", start: date(2026, 7, 15, 9), end: date(2026, 7, 15, 10, 30)),
            calendar: calendar
        )
        XCTAssertEqual(span.startMin, 540)
        XCTAssertEqual(span.endMin, 630)
    }

    func testEventRunningPastMidnightIsClampedToTheDay() {
        let span = CalendarSubscriptionService.minutes(
            for: event(uid: "a", start: date(2026, 7, 15, 23), end: date(2026, 7, 16, 1)),
            calendar: calendar
        )
        XCTAssertEqual(span.startMin, 1380)
        XCTAssertEqual(span.endMin, 1440, "must not spill past the end of the day")
    }

    func testZeroLengthEventStillOccupiesAMinute() {
        let start = date(2026, 7, 15, 9)
        let span = CalendarSubscriptionService.minutes(
            for: event(uid: "a", start: start, end: start),
            calendar: calendar
        )
        XCTAssertGreaterThan(span.endMin, span.startMin, "a block must have non-zero width")
    }

    /// A feed in another timezone must land on the right local minute — this is
    /// what makes the block sit in the correct row of the plan track.
    func testTZIDIsConvertedIntoTheViewersDay() {
        var shanghai = Calendar(identifier: .gregorian)
        shanghai.timeZone = TimeZone(identifier: "Asia/Shanghai")!

        let parsed = ICSParser.parseDate(
            "20260715T090000",
            params: ["TZID": "America/New_York"],
            calendar: shanghai
        )
        let start = try! XCTUnwrap(parsed?.date)
        // 09:00 New York on 2026-07-15 (EDT, UTC-4) == 21:00 Shanghai.
        let span = CalendarSubscriptionService.minutes(
            for: event(uid: "tz", start: start, end: start.addingTimeInterval(3600)),
            calendar: shanghai
        )
        XCTAssertEqual(span.startMin, 21 * 60)
        XCTAssertEqual(span.endMin, 22 * 60)
    }

    func testEventWithoutEndGetsAnHour() {
        let span = CalendarSubscriptionService.minutes(
            for: event(uid: "a", start: date(2026, 7, 15, 9)),
            calendar: calendar
        )
        XCTAssertEqual(span.endMin, 600)
    }

    // MARK: - Merge

    func testNewEventIsInserted() {
        let plan = CalendarSubscriptionService.merge(
            events: [event(uid: "a", start: date(2026, 7, 15, 9))],
            stored: [],
            calendar: calendar
        )
        XCTAssertEqual(plan.inserted.map(\.uid), ["a"])
        XCTAssertTrue(plan.updated.isEmpty)
        XCTAssertTrue(plan.removedIDs.isEmpty)
    }

    func testUnchangedEventIsLeftAlone() {
        let id = UUID()
        let plan = CalendarSubscriptionService.merge(
            events: [event(uid: "a", start: date(2026, 7, 15, 9), end: date(2026, 7, 15, 10))],
            stored: [stored(id, uid: "a", day: date(2026, 7, 15))],
            calendar: calendar
        )
        XCTAssertTrue(plan.inserted.isEmpty)
        XCTAssertTrue(plan.updated.isEmpty, "an identical event must not be rewritten")
        XCTAssertTrue(plan.removedIDs.isEmpty)
    }

    func testRenamedEventIsUpdatedNotReinserted() {
        let id = UUID()
        let plan = CalendarSubscriptionService.merge(
            events: [event(uid: "a", summary: "新标题", start: date(2026, 7, 15, 9), end: date(2026, 7, 15, 10))],
            stored: [stored(id, uid: "a", day: date(2026, 7, 15), title: "旧标题")],
            calendar: calendar
        )
        XCTAssertTrue(plan.inserted.isEmpty, "matching uid+day must update, never duplicate")
        XCTAssertEqual(plan.updated.map(\.existingID), [id])
        XCTAssertTrue(plan.removedIDs.isEmpty)
    }

    func testEventDroppedFromFeedIsRemoved() {
        let id = UUID()
        let plan = CalendarSubscriptionService.merge(
            events: [],
            stored: [stored(id, uid: "gone", day: date(2026, 7, 15))],
            calendar: calendar
        )
        XCTAssertEqual(plan.removedIDs, [id])
    }

    func testSameUIDOnDifferentDaysAreSeparateTodos() {
        let id = UUID()
        let plan = CalendarSubscriptionService.merge(
            events: [
                event(uid: "repeat", start: date(2026, 7, 15, 9), end: date(2026, 7, 15, 10)),
                event(uid: "repeat", start: date(2026, 7, 16, 9), end: date(2026, 7, 16, 10))
            ],
            stored: [stored(id, uid: "repeat", day: date(2026, 7, 15))],
            calendar: calendar
        )
        XCTAssertEqual(plan.inserted.count, 1, "the second day is its own todo")
        XCTAssertTrue(plan.removedIDs.isEmpty)
    }

    // MARK: - Applying to the store

    @MainActor
    func testRefreshKeepsLocalCompletion() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let subscription = CalendarSubscription(url: "https://example.com/a.ics")
        context.insert(subscription)
        try context.save()

        let start = date(2026, 7, 15, 9)
        CalendarSubscriptionService.apply(
            events: [event(uid: "a", summary: "会议", start: start, end: date(2026, 7, 15, 10))],
            to: subscription, in: context, calendar: calendar
        )

        let todo = try XCTUnwrap(try context.fetch(FetchDescriptor<SubscribedTodo>()).first)
        todo.setDone(true)
        todo.showsInPlan = false
        try context.save()

        // Same feed again, with the title changed upstream.
        CalendarSubscriptionService.apply(
            events: [event(uid: "a", summary: "会议（改名）", start: start, end: date(2026, 7, 15, 10))],
            to: subscription, in: context, calendar: calendar
        )

        let after = try context.fetch(FetchDescriptor<SubscribedTodo>())
        XCTAssertEqual(after.count, 1, "refresh must not duplicate")
        XCTAssertEqual(after.first?.title, "会议（改名）", "feed owns the title")
        XCTAssertTrue(after.first?.done ?? false, "local completion must survive a refresh")
        XCTAssertFalse(after.first?.showsInPlan ?? true, "the user's plan-visibility choice must survive a refresh")
    }

    @MainActor
    func testNewRecurringOccurrenceInheritsSeriesCategory() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let subscription = CalendarSubscription(url: "https://example.com/a.ics")
        let category = Category(name: "教学", colorHex: "#123456", sortOrder: 0)
        let first = SubscribedTodo(
            uid: "first", subscriptionID: subscription.id, title: "每周课",
            date: date(2026, 7, 15), startMin: 540, endMin: 600, isAllDay: false,
            calendar: calendar
        )
        first.recurrenceID = "weekly-series"
        first.category = category
        context.insert(subscription)
        context.insert(category)
        context.insert(first)
        try context.save()

        CalendarSubscriptionService.apply(
            events: [
                event(
                    uid: "first", start: date(2026, 7, 15, 9),
                    end: date(2026, 7, 15, 10), recurrenceID: "weekly-series"
                ),
                event(
                    uid: "future", start: date(2026, 7, 22, 9),
                    end: date(2026, 7, 22, 10), recurrenceID: "weekly-series"
                )
            ],
            to: subscription,
            in: context,
            calendar: calendar
        )

        let rows = try context.fetch(FetchDescriptor<SubscribedTodo>())
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.category?.id == category.id })
    }

    @MainActor
    func testEventsRemovedUpstreamDisappear() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let subscription = CalendarSubscription(url: "https://example.com/a.ics")
        context.insert(subscription)
        try context.save()

        CalendarSubscriptionService.apply(
            events: [event(uid: "a", start: date(2026, 7, 15, 9))],
            to: subscription, in: context, calendar: calendar
        )
        XCTAssertEqual(try context.fetch(FetchDescriptor<SubscribedTodo>()).count, 1)

        CalendarSubscriptionService.apply(
            events: [], to: subscription, in: context, calendar: calendar
        )
        XCTAssertTrue(try context.fetch(FetchDescriptor<SubscribedTodo>()).isEmpty)
    }

    @MainActor
    func testOneSubscriptionDoesNotDeleteAnothersTodos() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let a = CalendarSubscription(url: "https://example.com/a.ics")
        let b = CalendarSubscription(url: "https://example.com/b.ics")
        context.insert(a)
        context.insert(b)
        try context.save()

        CalendarSubscriptionService.apply(
            events: [event(uid: "from-a", start: date(2026, 7, 15, 9))],
            to: a, in: context, calendar: calendar
        )
        CalendarSubscriptionService.apply(
            events: [event(uid: "from-b", start: date(2026, 7, 15, 11))],
            to: b, in: context, calendar: calendar
        )
        // Refreshing A to empty must leave B's todo untouched.
        CalendarSubscriptionService.apply(events: [], to: a, in: context, calendar: calendar)

        let remaining = try context.fetch(FetchDescriptor<SubscribedTodo>())
        XCTAssertEqual(remaining.map(\.uid), ["from-b"])
    }

    // MARK: - Recurring feeds

    private func recurringEvent(_ start: Date, rrule: String) -> ICSEvent {
        ICSEvent(
            uid: "weekly", summary: "周会", start: start,
            end: start.addingTimeInterval(3600), isAllDay: false, rrule: rrule
        )
    }

    func testARRULEEventBecomesOneTodoPerOccurrence() {
        let start = date(2026, 7, 15, 9)
        let expanded = CalendarSubscriptionService.expand(
            [recurringEvent(start, rrule: "FREQ=DAILY;COUNT=3")],
            window: date(2026, 7, 1)...date(2026, 7, 31),
            calendar: calendar
        )
        XCTAssertEqual(expanded.count, 3, "a repeating event must not collapse into one todo")
    }

    func testExpandedOccurrencesKeepTheirDuration() {
        let start = date(2026, 7, 15, 9)
        let expanded = CalendarSubscriptionService.expand(
            [recurringEvent(start, rrule: "FREQ=DAILY;COUNT=2")],
            window: date(2026, 7, 1)...date(2026, 7, 31),
            calendar: calendar
        )
        for occurrence in expanded {
            let span = CalendarSubscriptionService.minutes(for: occurrence, calendar: calendar)
            XCTAssertEqual(span.endMin - span.startMin, 60)
        }
    }

    func testExpandedOccurrencesShareTheUIDButLandOnDifferentDays() {
        let start = date(2026, 7, 15, 9)
        let expanded = CalendarSubscriptionService.expand(
            [recurringEvent(start, rrule: "FREQ=DAILY;COUNT=3")],
            window: date(2026, 7, 1)...date(2026, 7, 31),
            calendar: calendar
        )
        XCTAssertEqual(Set(expanded.map(\.uid)).count, 1)
        let dayKeys = expanded.map { PlanCompletion.dayKey(for: $0.start, calendar: calendar) }
        XCTAssertEqual(Set(dayKeys).count, 3, "each occurrence needs its own day, or they merge")
    }

    func testANonRecurringEventIsUnaffectedByExpansion() {
        let plain = event(uid: "one", start: date(2026, 7, 15, 9), end: date(2026, 7, 15, 10))
        let expanded = CalendarSubscriptionService.expand(
            [plain], window: date(2026, 7, 1)...date(2026, 7, 31), calendar: calendar
        )
        XCTAssertEqual(expanded.count, 1)
        XCTAssertEqual(expanded.first?.uid, "one")
    }

    @MainActor
    func testStoringExpandedOccurrencesCreatesSeparateTodos() throws {
        let context = ModelContext(ModelContainerFactory.makeInMemoryForTesting())
        let subscription = CalendarSubscription(url: "https://example.com/a.ics")
        context.insert(subscription)
        try context.save()

        let expanded = CalendarSubscriptionService.expand(
            [recurringEvent(date(2026, 7, 15, 9), rrule: "FREQ=DAILY;COUNT=3")],
            window: date(2026, 7, 1)...date(2026, 7, 31),
            calendar: calendar
        )
        CalendarSubscriptionService.apply(
            events: expanded, to: subscription, in: context, calendar: calendar
        )

        XCTAssertEqual(
            try context.fetch(FetchDescriptor<SubscribedTodo>()).count, 3,
            "same uid, different days — they must not overwrite one another"
        )
    }
}
