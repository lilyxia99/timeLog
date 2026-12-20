import XCTest
import SwiftData

final class AppIntentsTests: XCTestCase {
    @MainActor
    func testAddPlainTodoIntentStoresOptionalNote() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        var intent = AddPlainTodoIntent()
        intent.title = "买牛奶"
        intent.note = "记得买无乳糖的"
        intent.date = Date(timeIntervalSince1970: 1_788_240_000)
        intent.testContainer = container

        _ = try await intent.perform()

        let context = ModelContext(container)
        let memo = try XCTUnwrap(try context.fetch(FetchDescriptor<Memo>()).first)
        XCTAssertEqual(memo.text, "买牛奶\n记得买无乳糖的")
        XCTAssertEqual(memo.date, Calendar.current.startOfDay(for: intent.date!))
        XCTAssertFalse(memo.done)
    }

    @MainActor
    func testUpdateCurrentNoteIntentUpdatesRunningEntry() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first
        )
        let entry = TrackingService.start(category: category, in: context)
        var intent = UpdateCurrentNoteIntent()
        intent.note = "快捷指令备注"
        intent.appendToExisting = false
        intent.testContainer = container

        _ = try await intent.perform()

        let verificationContext = ModelContext(container)
        let entryID = entry.id
        let updated = try XCTUnwrap(
            try verificationContext.fetch(
                FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.id == entryID })
            ).first
        )
        XCTAssertEqual(updated.notes, "快捷指令备注")
    }

    @MainActor
    func testUpdateCurrentNoteIntentFallsBackToLatestClosedEntry() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(
            try context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])).first
        )
        let entry = TimeEntry(
            category: category,
            startTs: Date.now.addingTimeInterval(-120),
            endTs: Date.now.addingTimeInterval(-60),
            notes: "原备注"
        )
        context.insert(entry)
        try context.save()
        var intent = UpdateCurrentNoteIntent()
        intent.note = "追加内容"
        intent.appendToExisting = true
        intent.testContainer = container

        _ = try await intent.perform()

        let verificationContext = ModelContext(container)
        let entryID = entry.id
        let updated = try XCTUnwrap(
            try verificationContext.fetch(
                FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.id == entryID })
            ).first
        )
        XCTAssertEqual(updated.notes, "原备注\n追加内容")
    }
    func testStartCategoryIntentStartsTrackingForGivenCategory() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)

        var intent = StartCategoryIntent()
        intent.category = CategoryEntity(id: cat.id, name: cat.name, colorHex: cat.colorHex)
        intent.testContainer = container

        _ = try await intent.perform()

        let running = TrackingService.runningEntry(in: context)
        XCTAssertEqual(running?.category?.id, cat.id)
    }

    func testOldLiveActivityCannotStopANewerTimer() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        let old = TrackingService.start(category: cat, in: context)
        let current = TrackingService.start(category: cat, in: context)
        await StopTrackingIntent.stop(in: container, expectedID: old.id)
        XCTAssertEqual(TrackingService.runningEntry(in: ModelContext(container))?.id, current.id)
        await StopTrackingIntent.stop(in: container, expectedID: current.id)
        XCTAssertNil(TrackingService.runningEntry(in: ModelContext(container)))
    }

    func testStopTrackingIntentEndsRunningEntry() async throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let cat = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        TrackingService.start(category: cat, in: context)

        var intent = StopTrackingIntent()
        intent.testContainer = container
        _ = try await intent.perform()

        XCTAssertNil(TrackingService.runningEntry(in: context))
    }
}

@MainActor
final class DailySummaryIntentTests: XCTestCase {
    private func makeContext() throws -> ModelContext {
        let container = try ModelContainer(
            for: Schema([Category.self, TimeEntry.self, PlanEntry.self, PlanCompletion.self, Memo.self, DailySummary.self, CalendarSubscription.self, SubscribedTodo.self, PlanScheduleSegment.self, IrregularOccurrence.self, PlanSkippedOccurrence.self, HabitGoal.self, Medal.self]),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return ModelContext(container)
    }

    func testSummaryIsCreatedWhenTheDayHasNoneYet() throws {
        let context = try makeContext()

        let summary = DailySummaryWriter.summary(for: .morning, on: .now, in: context)

        XCTAssertEqual(summary.kind, .morning)
        XCTAssertEqual(summary.text, "")
    }

    func testTheSameSummaryIsReusedOnRepeatedRuns() throws {
        let context = try makeContext()

        let first = DailySummaryWriter.summary(for: .evening, on: .now, in: context)
        first.text = "已经写过"
        let second = DailySummaryWriter.summary(for: .evening, on: .now, in: context)

        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.text, "已经写过")
    }

    func testMorningAndEveningAreSeparate() throws {
        let context = try makeContext()

        let morning = DailySummaryWriter.summary(for: .morning, on: .now, in: context)
        let evening = DailySummaryWriter.summary(for: .evening, on: .now, in: context)

        XCTAssertNotEqual(morning.id, evening.id)
    }

    func testReplacingOverwritesAndAppendingAddsALine() {
        XCTAssertEqual(
            DailySummaryWriter.merged(existing: "旧的", adding: "新的", append: false),
            "新的"
        )
        XCTAssertEqual(
            DailySummaryWriter.merged(existing: "旧的", adding: "新的", append: true),
            "旧的\n新的"
        )
    }

    func testAppendingToAnEmptySummaryHasNoLeadingBlankLine() {
        XCTAssertEqual(
            DailySummaryWriter.merged(existing: "", adding: "第一句", append: true),
            "第一句"
        )
    }

    func testAppendingNothingLeavesTheSummaryAlone() {
        XCTAssertEqual(
            DailySummaryWriter.merged(existing: "已经写过", adding: "", append: true),
            "已经写过"
        )
    }

    func testSlotsMapToTheMatchingKind() {
        XCTAssertEqual(DailySummarySlot.morning.kind, .morning)
        XCTAssertEqual(DailySummarySlot.evening.kind, .evening)
    }
}
