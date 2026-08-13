import XCTest

final class HabitGoalMultiSourceTests: XCTestCase {
    private func entry(_ category: Category, minutes: Int, atHour hour: Int) -> TimeEntry {
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(hour) * 3600)
        return TimeEntry(category: category, startTs: start, endTs: start.addingTimeInterval(Double(minutes) * 60))
    }

    func testGoalWithNoExtraCategoriesCountsOnlyItsOwn() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let reading = Category(name: "阅读", colorHex: "#4C6EF5", sortOrder: 1)
        let goal = HabitGoal(title: "创作", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60)

        let minutes = HabitGoalService.minutes(
            for: goal, on: .now,
            entries: [entry(writing, minutes: 30, atHour: 9), entry(reading, minutes: 40, atHour: 11)]
        )

        XCTAssertEqual(minutes, 30)
    }

    func testExtraCategoriesAreCountedTowardsTheSameGoal() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let reading = Category(name: "阅读", colorHex: "#4C6EF5", sortOrder: 1)
        let goal = HabitGoal(
            title: "创作与阅读", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60,
            additionalCategoryIDs: [reading.id]
        )

        let minutes = HabitGoalService.minutes(
            for: goal, on: .now,
            entries: [entry(writing, minutes: 30, atHour: 9), entry(reading, minutes: 40, atHour: 11)]
        )

        XCTAssertEqual(minutes, 70)
    }

    func testCountedCategoriesPutThePrimaryFirst() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let reading = Category(name: "阅读", colorHex: "#4C6EF5", sortOrder: 1)
        let goal = HabitGoal(
            title: "创作与阅读", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60,
            additionalCategoryIDs: [reading.id]
        )

        XCTAssertEqual(goal.countedCategoryIDs, [writing.id, reading.id])
    }

    func testPrimaryCategoryIsNeverStoredTwice() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let reading = Category(name: "阅读", colorHex: "#4C6EF5", sortOrder: 1)
        let goal = HabitGoal(
            title: "创作", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60,
            additionalCategoryIDs: [writing.id, reading.id, reading.id]
        )

        XCTAssertEqual(goal.additionalCategoryIDs, [reading.id])
        XCTAssertEqual(goal.countedCategoryIDs, [writing.id, reading.id])
    }

    func testAssigningExtraCategoriesLaterRoundTrips() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let reading = Category(name: "阅读", colorHex: "#4C6EF5", sortOrder: 1)
        let study = Category(name: "研读学习", colorHex: "#F2C230", sortOrder: 2)
        let goal = HabitGoal(title: "创作", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60)

        goal.additionalCategoryIDs = [reading.id, study.id]

        XCTAssertEqual(goal.additionalCategoryIDs, [reading.id, study.id])
    }

    func testExistingGoalsDefaultToNoExtraCategories() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let goal = HabitGoal(title: "创作", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60)

        XCTAssertEqual(goal.additionalCategoryIDsRaw, "")
        XCTAssertTrue(goal.additionalCategoryIDs.isEmpty)
    }
}

final class HabitGoalMultiPlanSourceTests: XCTestCase {
    private func linkedEntry(_ category: Category, planID: UUID, minutes: Int, atHour hour: Int) -> TimeEntry {
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(hour) * 3600)
        let entry = TimeEntry(category: category, startTs: start, endTs: start.addingTimeInterval(Double(minutes) * 60))
        entry.linkedPlanID = planID
        return entry
    }

    func testMinutesCountEveryLinkedTodo() {
        let teaching = Category(name: "教学", colorHex: "#F2C230", sortOrder: 0)
        let prep = UUID()
        let marking = UUID()
        let goal = HabitGoal(
            title: "教学", categoryID: teaching.id, kind: .dailyMinimum, targetMinutes: 60,
            completionSource: .recurringTodo, completionPlanID: prep,
            additionalPlanIDs: [marking]
        )

        let minutes = HabitGoalService.minutes(
            for: goal, on: .now,
            entries: [
                linkedEntry(teaching, planID: prep, minutes: 25, atHour: 9),
                linkedEntry(teaching, planID: marking, minutes: 35, atHour: 14)
            ]
        )

        XCTAssertEqual(minutes, 60)
    }

    func testUnselectedTodoIsNotCounted() {
        let teaching = Category(name: "教学", colorHex: "#F2C230", sortOrder: 0)
        let prep = UUID()
        let goal = HabitGoal(
            title: "备课", categoryID: teaching.id, kind: .dailyMinimum, targetMinutes: 60,
            completionSource: .recurringTodo, completionPlanID: prep
        )

        let minutes = HabitGoalService.minutes(
            for: goal, on: .now,
            entries: [
                linkedEntry(teaching, planID: prep, minutes: 25, atHour: 9),
                linkedEntry(teaching, planID: UUID(), minutes: 35, atHour: 14)
            ]
        )

        XCTAssertEqual(minutes, 25)
    }

    func testCountedPlanIDsPutThePrimaryFirstAndDropDuplicates() {
        let prep = UUID()
        let marking = UUID()
        let goal = HabitGoal(
            title: "教学", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 60,
            completionSource: .recurringTodo, completionPlanID: prep,
            additionalPlanIDs: [prep, marking, marking]
        )

        XCTAssertEqual(goal.countedPlanIDs, [prep, marking])
    }

    func testCategoryGoalCountsNoTodos() {
        let goal = HabitGoal(title: "创作", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 60)
        XCTAssertTrue(goal.countedPlanIDs.isEmpty)
    }
}

final class HabitGoalCombinedSourceTests: XCTestCase {
    private func entry(_ category: Category, planID: UUID? = nil, minutes: Int, atHour hour: Int) -> TimeEntry {
        let start = Calendar.current.startOfDay(for: .now).addingTimeInterval(Double(hour) * 3600)
        let entry = TimeEntry(category: category, startTs: start, endTs: start.addingTimeInterval(Double(minutes) * 60))
        entry.linkedPlanID = planID
        return entry
    }

    func testCategoryAndTodoSourcesAreCountedTogether() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let teaching = Category(name: "教学", colorHex: "#F2C230", sortOrder: 1)
        let prep = UUID()
        let goal = HabitGoal(
            title: "产出", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60,
            completionSource: .category,
            completionSources: [.category, .recurringTodo],
            completionPlanID: prep
        )

        let minutes = HabitGoalService.minutes(
            for: goal, on: .now,
            entries: [
                entry(writing, minutes: 20, atHour: 9),
                entry(teaching, planID: prep, minutes: 40, atHour: 14)
            ]
        )

        XCTAssertEqual(minutes, 60)
    }

    func testAnEntryMatchingBothSourcesIsCountedOnce() {
        let writing = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let prep = UUID()
        let goal = HabitGoal(
            title: "产出", categoryID: writing.id, kind: .dailyMinimum, targetMinutes: 60,
            completionSources: [.category, .recurringTodo],
            completionPlanID: prep
        )

        // Same entry is in the counted category *and* linked to the counted todo.
        let minutes = HabitGoalService.minutes(
            for: goal, on: .now,
            entries: [entry(writing, planID: prep, minutes: 30, atHour: 9)]
        )

        XCTAssertEqual(minutes, 30)
    }

    func testBothTodoKindsCanBeCountedAtOnce() {
        let goal = HabitGoal(
            title: "教学", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 60,
            completionSources: [.recurringTodo, .irregularTodo]
        )

        XCTAssertTrue(goal.counts(.recurringTodo))
        XCTAssertTrue(goal.counts(.irregularTodo))
        XCTAssertFalse(goal.counts(.category))
    }

    func testGoalsSavedBeforeMultiSelectFallBackToTheirSingleSource() {
        let goal = HabitGoal(
            title: "旧目标", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 60,
            completionSource: .irregularTodo
        )

        XCTAssertEqual(goal.completionSourcesRaw, "")
        XCTAssertEqual(goal.completionSources, [.irregularTodo])
        XCTAssertTrue(goal.counts(.irregularTodo))
        XCTAssertFalse(goal.counts(.category))
    }

    func testAssigningSourcesKeepsTheLegacyFieldPointingAtTheFirst() {
        let goal = HabitGoal(title: "目标", categoryID: UUID(), kind: .dailyMinimum, targetMinutes: 60)

        goal.completionSources = [.recurringTodo, .category]

        XCTAssertEqual(goal.completionSource, .recurringTodo)
        XCTAssertEqual(goal.completionSources, [.recurringTodo, .category])
    }
}
