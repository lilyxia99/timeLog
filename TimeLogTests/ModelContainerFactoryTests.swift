import XCTest
import SwiftData
import SQLite3

final class ModelContainerFactoryTests: XCTestCase {
    func testInMemoryContainerSeedsTenDefaultCategories() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let categories = try context.fetch(FetchDescriptor<Category>())
        XCTAssertEqual(categories.count, 10)
        XCTAssertTrue(categories.contains { $0.name == "创作" && $0.colorHex == "#E2637A" })
        XCTAssertTrue(categories.contains { $0.name == "狗" && $0.colorHex == "#8A7A2E" })
    }

    func testSeedingIsIdempotent() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        ModelContainerFactory.seedDefaultCategoriesIfNeeded(in: container)
        let categories = try context.fetch(FetchDescriptor<Category>())
        XCTAssertEqual(categories.count, 10, "seeding twice must not duplicate categories")
    }

    func testTimeEntryIsRunningReflectsNilEndTs() {
        let cat = Category(name: "test", colorHex: "#000000", sortOrder: 0)
        let running = TimeEntry(category: cat, startTs: .now, endTs: nil)
        let finished = TimeEntry(category: cat, startTs: .now, endTs: .now)
        XCTAssertTrue(running.isRunning)
        XCTAssertFalse(finished.isRunning)
    }

    func testRenamingCategoryPreservesExistingTimeEntryRelationship() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(
            context.fetch(FetchDescriptor<Category>()).first
        )
        let categoryID = category.id
        let entry = TimeEntry(
            category: category,
            startTs: Date(timeIntervalSince1970: 100),
            endTs: Date(timeIntervalSince1970: 200)
        )
        context.insert(entry)
        try context.save()

        category.name = "改名后的分类"
        try context.save()

        let savedEntry = try XCTUnwrap(
            context.fetch(FetchDescriptor<TimeEntry>()).first
        )
        XCTAssertEqual(savedEntry.category?.id, categoryID)
        XCTAssertEqual(savedEntry.category?.name, "改名后的分类")
    }

    func testLegacyStoreMigrationCopiesSQLiteAndWALWithoutOverwritingSharedStore() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = root.appendingPathComponent("legacy/TimeLog.sqlite")
        let shared = root.appendingPathComponent("shared/TimeLog.sqlite")
        try fileManager.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("legacy-db".utf8).write(to: legacy)
        try Data("legacy-wal".utf8).write(to: URL(fileURLWithPath: legacy.path + "-wal"))

        ModelContainerFactory.migrateStoreFilesIfNeeded(from: legacy, to: shared)

        XCTAssertEqual(try Data(contentsOf: shared), Data("legacy-db".utf8))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: shared.path + "-wal")), Data("legacy-wal".utf8))

        try Data("shared-db".utf8).write(to: shared)
        ModelContainerFactory.migrateStoreFilesIfNeeded(from: legacy, to: shared)
        XCTAssertEqual(try Data(contentsOf: shared), Data("shared-db".utf8))
    }

    func testLegacyStoreReplacesSharedStoreThatHasNoUserRecords() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let legacy = root.appendingPathComponent("legacy/TimeLog.sqlite")
        let shared = root.appendingPathComponent("shared/TimeLog.sqlite")
        try fileManager.createDirectory(at: legacy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: shared.deletingLastPathComponent(), withIntermediateDirectories: true)
        addTeardownBlock { try? fileManager.removeItem(at: root) }

        try createMigrationStore(at: legacy, entryIDs: [1, 2, 3])
        try createMigrationStore(at: shared, entryIDs: [])

        ModelContainerFactory.migrateStoreFilesIfNeeded(from: legacy, to: shared)

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(shared.path, &database, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(scalarInt(database, "SELECT COUNT(*) FROM ZTIMEENTRY;"), 3)
    }

    func testRepairDanglingCategoryReferencesPreservesEntriesAndClearsLinks() throws {
        let storeURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("sqlite")
        addTeardownBlock { try? FileManager.default.removeItem(at: storeURL) }

        var database: OpaquePointer?
        XCTAssertEqual(sqlite3_open(storeURL.path, &database), SQLITE_OK)
        let setup = """
        CREATE TABLE ZCATEGORY (Z_PK INTEGER PRIMARY KEY);
        CREATE TABLE ZTIMEENTRY (Z_PK INTEGER PRIMARY KEY, ZCATEGORY INTEGER);
        CREATE TABLE ZPLANENTRY (Z_PK INTEGER PRIMARY KEY, ZCATEGORY INTEGER);
        INSERT INTO ZCATEGORY VALUES (2);
        INSERT INTO ZTIMEENTRY VALUES (29, 1), (31, 2);
        INSERT INTO ZPLANENTRY VALUES (7, 1), (8, 2);
        """
        XCTAssertEqual(sqlite3_exec(database, setup, nil, nil, nil), SQLITE_OK)
        sqlite3_close(database)

        XCTAssertTrue(ModelContainerFactory.repairDanglingCategoryReferences(at: storeURL))

        database = nil
        XCTAssertEqual(sqlite3_open_v2(storeURL.path, &database, SQLITE_OPEN_READONLY, nil), SQLITE_OK)
        defer { sqlite3_close(database) }
        XCTAssertEqual(
            scalarInt(database, "SELECT COUNT(*) FROM ZTIMEENTRY WHERE Z_PK = 29 AND ZCATEGORY IS NULL;"),
            1
        )
        XCTAssertEqual(
            scalarInt(database, "SELECT COUNT(*) FROM ZPLANENTRY WHERE Z_PK = 7 AND ZCATEGORY IS NULL;"),
            1
        )
        XCTAssertEqual(scalarInt(database, "SELECT COUNT(*) FROM ZTIMEENTRY;"), 2)
        XCTAssertEqual(scalarInt(database, "SELECT COUNT(*) FROM ZPLANENTRY;"), 2)
        XCTAssertEqual(scalarInt(database, "SELECT ZCATEGORY FROM ZTIMEENTRY WHERE Z_PK = 31;"), 2)
        XCTAssertEqual(scalarInt(database, "SELECT ZCATEGORY FROM ZPLANENTRY WHERE Z_PK = 8;"), 2)
    }

    func testWidgetFetchLimitKeepsNewestTimeEntries() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        let now = Date(timeIntervalSince1970: 2_000_000)
        for offset in 1...5 {
            let start = now.addingTimeInterval(TimeInterval(-offset * 60))
            context.insert(TimeEntry(category: category, startTs: start, endTs: start.addingTimeInterval(30)))
        }
        try context.save()

        let fetched = WidgetFetch.entries(
            in: context, days: 2, endingAt: now, limit: 3
        )

        XCTAssertEqual(fetched.count, 3)
        XCTAssertEqual(fetched.map(\.startTs), fetched.map(\.startTs).sorted())
        XCTAssertEqual(fetched.last?.startTs, now.addingTimeInterval(-60))
        XCTAssertFalse(fetched.contains { $0.startTs == now.addingTimeInterval(-5 * 60) })
    }

    private func scalarInt(_ database: OpaquePointer?, _ sql: String) -> Int {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else { return -1 }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else { return -1 }
        return Int(sqlite3_column_int(statement, 0))
    }

    private func createMigrationStore(at url: URL, entryIDs: [Int]) throws {
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            throw NSError(domain: "ModelContainerFactoryTests", code: 1)
        }
        defer { sqlite3_close(database) }
        XCTAssertEqual(
            sqlite3_exec(database, "CREATE TABLE ZTIMEENTRY (Z_PK INTEGER PRIMARY KEY);", nil, nil, nil),
            SQLITE_OK
        )
        for id in entryIDs {
            XCTAssertEqual(
                sqlite3_exec(database, "INSERT INTO ZTIMEENTRY VALUES (\(id));", nil, nil, nil),
                SQLITE_OK
            )
        }
    }
}
