import XCTest
import SwiftData

/// 小目标 have to survive a WebDAV backup and restore, including the fields
/// added after the feature shipped — the extra categories and the custom
/// colour. Restoring reuses the original ids, so the wipe has to be committed
/// before the goals are re-inserted.
final class HabitGoalBackupRoundTripTests: XCTestCase {
    private func makeContext() -> ModelContext {
        ModelContext(ModelContainerFactory.makeInMemoryForTesting())
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: y, month: m, day: d))!
    }

    @MainActor
    func testGoalWithExtraCategoriesAndCustomColourSurvivesBackupAndRestore() throws {
        let context = makeContext()
        let primary = Category(id: UUID(), name: "阅读", colorHex: "#00FF00", sortOrder: 0)
        let extraA = Category(id: UUID(), name: "写作", colorHex: "#0000FF", sortOrder: 1)
        let extraB = Category(id: UUID(), name: "复盘", colorHex: "#FF00FF", sortOrder: 2)
        for category in [primary, extraA, extraB] { context.insert(category) }

        let goalID = UUID()
        let goal = HabitGoal(
            id: goalID,
            title: "每天读书",
            subtitle: "含写作与复盘",
            categoryID: primary.id,
            kind: .dailyMinimum,
            targetMinutes: 45,
            weekdayMask: 0b001_1111,
            startDate: day(2026, 7, 1),
            endDate: day(2026, 12, 31),
            completionSources: [.category, .recurringTodo],
            completionPeriod: .week,
            completionEveryN: 2,
            additionalCategoryIDs: [extraA.id, extraB.id],
            customColorHex: "#123456",
            warningEnabled: true,
            warningMinuteOfDay: 19 * 60 + 30,
            warningLeadMinutes: 12
        )
        context.insert(goal)
        try context.save()

        // Backup, then read the bytes back the way a restore does.
        let payload = try BackupPayload.make(in: context)
        XCTAssertEqual(payload.habitGoals.count, 1, "the backup must carry 小目标")
        let data = try BackupExporter.data(for: payload, format: .json)
        let decoded = try BackupExporter.payload(from: data, format: .json)

        // Wipe first and commit, so the re-insert under the same id is legal.
        for existing in try context.fetch(FetchDescriptor<HabitGoal>()) { context.delete(existing) }
        for category in try context.fetch(FetchDescriptor<Category>()) { context.delete(category) }
        try context.save()

        for dto in decoded.categories {
            context.insert(Category(id: dto.id, name: dto.name, colorHex: dto.colorHex, sortOrder: dto.sortOrder))
        }
        for dto in decoded.habitGoals { context.insert(HabitGoal(dto: dto)) }
        XCTAssertNoThrow(try context.save(), "re-inserting a goal under its original id must not fail")

        let restored = try XCTUnwrap(try context.fetch(FetchDescriptor<HabitGoal>()).first)
        XCTAssertEqual(try context.fetch(FetchDescriptor<HabitGoal>()).count, 1, "no duplicate goals")
        XCTAssertEqual(restored.id, goalID)
        XCTAssertEqual(restored.title, "每天读书")
        XCTAssertEqual(restored.subtitle, "含写作与复盘")
        XCTAssertEqual(restored.categoryID, primary.id)
        XCTAssertEqual(restored.kind, .dailyMinimum)
        XCTAssertEqual(restored.targetMinutes, 45)
        XCTAssertEqual(restored.weekdayMask, 0b001_1111)
        XCTAssertEqual(restored.additionalCategoryIDs, [extraA.id, extraB.id])
        XCTAssertEqual(restored.countedCategoryIDs, [primary.id, extraA.id, extraB.id])
        XCTAssertEqual(restored.customColorHex, "#123456")
        XCTAssertEqual(restored.completionSources, [.category, .recurringTodo])
        XCTAssertEqual(restored.completionPeriod, .week)
        XCTAssertEqual(restored.completionEveryN, 2)
        XCTAssertEqual(restored.startDate, day(2026, 7, 1))
        XCTAssertEqual(restored.endDate, day(2026, 12, 31))
        XCTAssertTrue(restored.warningEnabled)
        XCTAssertEqual(restored.warningMinuteOfDay, 19 * 60 + 30)
        XCTAssertEqual(restored.warningLeadMinutes, 12)
        XCTAssertTrue(restored.enabled)
    }

    /// A backup written before 小目标 were included still restores.
    func testPayloadWithoutHabitGoalsDecodes() throws {
        let json = Data(#"{"categories":[],"entries":[]}"#.utf8)
        let payload = try BackupExporter.payload(from: json, format: .json)
        XCTAssertTrue(payload.habitGoals.isEmpty)
    }
}
