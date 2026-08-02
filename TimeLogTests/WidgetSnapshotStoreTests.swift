import XCTest
import SwiftData

final class WidgetSnapshotStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "WidgetSnapshotStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
        super.tearDown()
    }

    func testSnapshotRoundTripsThroughDefaults() {
        let category = WidgetCategorySnapshot(id: UUID(), name: "创作", colorHex: "#FF3366")
        let snapshot = WidgetSnapshot(
            categories: [category],
            runningCategoryID: category.id,
            runningCategoryName: category.name,
            runningCategoryColorHex: category.colorHex,
            runningStartTs: Date(timeIntervalSince1970: 1234),
            savedAt: Date(timeIntervalSince1970: 1235)
        )

        WidgetSnapshotStore.save(snapshot, defaults: defaults)

        XCTAssertEqual(WidgetSnapshotStore.load(defaults: defaults), snapshot)
    }

    func testCorruptSnapshotReturnsNil() {
        defaults.set(Data("not-json".utf8), forKey: WidgetSnapshotStore.snapshotKey)
        XCTAssertNil(WidgetSnapshotStore.load(defaults: defaults))
    }

    func testOptimisticStartUpdatesRunningStateAndPreservesCategories() {
        let first = WidgetCategorySnapshot(id: UUID(), name: "创作", colorHex: "#111111")
        let second = WidgetCategorySnapshot(id: UUID(), name: "通勤", colorHex: "#222222")
        let previous = WidgetSnapshot(
            categories: [first, second],
            runningCategoryID: first.id,
            runningCategoryName: first.name,
            runningCategoryColorHex: first.colorHex,
            runningStartTs: Date(timeIntervalSince1970: 10),
            savedAt: Date(timeIntervalSince1970: 10)
        )
        let start = Date(timeIntervalSince1970: 20)

        let updated = WidgetRefresher.optimisticStartSnapshot(
            previous: previous,
            category: second,
            startTs: start
        )

        XCTAssertEqual(updated.categories, [first, second])
        XCTAssertEqual(updated.runningCategoryID, second.id)
        XCTAssertEqual(updated.runningCategoryName, second.name)
        XCTAssertEqual(updated.runningStartTs, start)
    }

    func testOptimisticStopClearsOnlyRunningState() {
        let category = WidgetCategorySnapshot(id: UUID(), name: "创作", colorHex: "#111111")
        let previous = WidgetSnapshot(
            categories: [category],
            runningCategoryID: category.id,
            runningCategoryName: category.name,
            runningCategoryColorHex: category.colorHex,
            runningStartTs: Date(timeIntervalSince1970: 10),
            savedAt: Date(timeIntervalSince1970: 10)
        )

        let stopped = WidgetRefresher.optimisticStopSnapshot(
            previous: previous,
            now: Date(timeIntervalSince1970: 20)
        )

        XCTAssertEqual(stopped?.categories, [category])
        XCTAssertNil(stopped?.runningCategoryID)
        XCTAssertNil(stopped?.runningStartTs)
    }

    func testOnlyRecentOptimisticSnapshotCanTemporarilyBeatDatabaseTruth() {
        let category = WidgetCategorySnapshot(id: UUID(), name: "创作", colorHex: "#111111")
        let now = Date(timeIntervalSince1970: 100)
        let database = WidgetSnapshot(
            categories: [category],
            runningCategoryID: category.id,
            runningCategoryName: category.name,
            runningCategoryColorHex: category.colorHex,
            runningStartTs: Date(timeIntervalSince1970: 10),
            savedAt: now
        )
        var optimistic = database
        optimistic.isOptimistic = true
        optimistic = WidgetSnapshot(
            categories: optimistic.categories,
            runningCategoryID: optimistic.runningCategoryID,
            runningCategoryName: optimistic.runningCategoryName,
            runningCategoryColorHex: optimistic.runningCategoryColorHex,
            runningStartTs: Date(timeIntervalSince1970: 99),
            savedAt: Date(timeIntervalSince1970: 99),
            isOptimistic: true
        )

        XCTAssertEqual(
            WidgetSnapshotStore.preferredSnapshot(cached: optimistic, database: database, now: now),
            optimistic
        )
        XCTAssertEqual(
            WidgetSnapshotStore.preferredSnapshot(
                cached: optimistic,
                database: database,
                now: now.addingTimeInterval(20)
            ),
            database
        )

        var nonOptimistic = optimistic
        nonOptimistic.isOptimistic = false
        XCTAssertEqual(
            WidgetSnapshotStore.preferredSnapshot(cached: nonOptimistic, database: database, now: now),
            database
        )
    }

    @MainActor
    func testRefresherSnapshotContainsRunningEntryAndOrderedCategories() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let categories = try context.fetch(
            FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)])
        )
        let runningCategory = categories[2]
        let start = Date(timeIntervalSince1970: 5_000)
        TrackingService.start(category: runningCategory, in: context, now: start)

        let snapshot = WidgetRefresher.makeWidgetSnapshot(
            context: context,
            now: start.addingTimeInterval(3)
        )

        XCTAssertEqual(snapshot.categories.map(\.id), categories.map(\.id))
        XCTAssertEqual(snapshot.runningCategoryID, runningCategory.id)
        XCTAssertEqual(snapshot.runningCategoryName, runningCategory.name)
        XCTAssertEqual(snapshot.runningStartTs, start)
    }
}
