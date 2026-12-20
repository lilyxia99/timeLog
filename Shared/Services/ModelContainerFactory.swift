import SwiftData
import Foundation
import SQLite3
import OSLog

enum ModelContainerFactory {
    private static let legacyMigrationCompletedKey = "legacyDocumentsStoreMigrationCompletedV3"
    private static let danglingCategoryRepairCompletedKey = "danglingCategoryRepairCompletedV1"
    private static let migrationLogger = Logger(
        subsystem: "com.homarr.timelog",
        category: "StoreMigration"
    )
    static func makeShared(migratingLegacyAppStore: Bool = false) -> ModelContainer {
        let schema = Schema([Category.self, TimeEntry.self, PlanEntry.self, PlanCompletion.self, Memo.self, DailySummary.self, CalendarSubscription.self, SubscribedTodo.self, PlanScheduleSegment.self, IrregularOccurrence.self, PlanSkippedOccurrence.self, HabitGoal.self, Medal.self, TargetTimeAllocation.self])
        let groupDefaults = UserDefaults(suiteName: AppGroup.id)
        let shouldMigrateLegacyStore = migratingLegacyAppStore
            && !(groupDefaults?.bool(forKey: legacyMigrationCompletedKey) ?? false)
        let storeURL: URL
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id) {
            storeURL = groupURL.appendingPathComponent("TimeLog.sqlite")
            if shouldMigrateLegacyStore {
                migrateLegacyAppStoreIfNeeded(to: storeURL)
            }
        } else if let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            storeURL = docs.appendingPathComponent("TimeLog.sqlite")
        } else {
            fatalError("Neither App Group nor Document Directory is available.")
        }
        // This is a one-time migration repair, not container setup. Running
        // two whole-table UPDATEs every time a widget provider or App Intent
        // opened the store repeatedly took a write lock and could exhaust the
        // extension's short execution window.
        let repairDefaults = groupDefaults ?? .standard
        if !repairDefaults.bool(forKey: danglingCategoryRepairCompletedKey),
           repairDanglingCategoryReferences(at: storeURL) {
            repairDefaults.set(true, forKey: danglingCategoryRepairCompletedKey)
        }
        let configuration = ModelConfiguration(schema: schema, url: storeURL)
        do {
            let container = try ModelContainer(for: schema, configurations: [configuration])
            seedDefaultCategoriesIfNeeded(in: container)
            if shouldMigrateLegacyStore,
               mergeLegacyAppStoreIfNeeded(into: container, schema: schema) {
                groupDefaults?.set(true, forKey: legacyMigrationCompletedKey)
            }
            return container
        } catch {
            fatalError("Failed to create shared ModelContainer: \(error)")
        }
    }

    /// Earlier builds could silently fall back to the app's Documents folder
    /// when the App Group entitlement was missing. Preserve that data the first
    /// time the correctly-entitled main app opens the shared store.
    static func migrateLegacyAppStoreIfNeeded(
        to sharedStoreURL: URL,
        fileManager: FileManager = .default
    ) {
        guard let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }

        let legacyStoreURL = documentsURL.appendingPathComponent("TimeLog.sqlite")
        migrateStoreFilesIfNeeded(
            from: legacyStoreURL,
            to: sharedStoreURL,
            fileManager: fileManager
        )
    }

    /// Merge records created on both sides after an unsigned simulator build
    /// caused the app and widget to diverge. Stable UUIDs prevent duplicates;
    /// summaries additionally merge by day/kind so an old non-empty summary
    /// replaces an empty placeholder.
    private static func mergeLegacyAppStoreIfNeeded(
        into sharedContainer: ModelContainer,
        schema: Schema,
        fileManager: FileManager = .default
    ) -> Bool {
        guard let documentsURL = fileManager.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return false
        }
        let legacyURL = documentsURL.appendingPathComponent("TimeLog.sqlite")
        guard fileManager.fileExists(atPath: legacyURL.path) else { return true }
        guard let legacyCount = userRowCount(at: legacyURL) else { return false }
        guard legacyCount > 0 else { return true }

        let configuration = ModelConfiguration(schema: schema, url: legacyURL)
        guard let legacyContainer = try? ModelContainer(
            for: schema,
            configurations: [configuration]
        ) else {
            migrationLogger.error("Could not open legacy store for record merge")
            return false
        }

        let source = ModelContext(legacyContainer)
        let destination = ModelContext(sharedContainer)
        do {
            let sourceCategories = try source.fetch(FetchDescriptor<Category>())
            var destinationCategories = try destination.fetch(FetchDescriptor<Category>())
            var categoriesByID = Dictionary(
                uniqueKeysWithValues: destinationCategories.map { ($0.id, $0) }
            )
            var categoriesByName: [String: Category] = [:]
            for category in destinationCategories {
                categoriesByName[category.name] = category
            }
            for category in sourceCategories where categoriesByID[category.id] == nil {
                if let matching = categoriesByName[category.name] {
                    categoriesByID[category.id] = matching
                } else {
                    let copy = Category(
                        id: category.id,
                        name: category.name,
                        colorHex: category.colorHex,
                        sortOrder: category.sortOrder
                    )
                    destination.insert(copy)
                    destinationCategories.append(copy)
                    categoriesByID[category.id] = copy
                    categoriesByName[category.name] = copy
                }
            }

            let sourcePlans = try source.fetch(FetchDescriptor<PlanEntry>())
            var plansByID = Dictionary(
                uniqueKeysWithValues: try destination.fetch(FetchDescriptor<PlanEntry>())
                    .map { ($0.id, $0) }
            )
            for plan in sourcePlans where plansByID[plan.id] == nil {
                let copy = PlanEntry(
                    id: plan.id,
                    category: plan.category.flatMap { categoriesByID[$0.id] },
                    date: plan.date,
                    startMin: plan.startMin,
                    endMin: plan.endMin,
                    todo: plan.todo,
                    done: plan.done,
                    repeatType: plan.repeatType,
                    everyN: plan.everyN,
                    weekdayMask: plan.weekdayMask,
                    monthlyDay: plan.monthlyDay,
                    monthlyNth: plan.monthlyNth,
                    monthlyWeekday: plan.monthlyWeekday
                )
                destination.insert(copy)
                plansByID[copy.id] = copy
            }

            let existingEntries = try destination.fetch(FetchDescriptor<TimeEntry>())
            var entryIDs = Set(existingEntries.map(\.id))
            for entry in try source.fetch(FetchDescriptor<TimeEntry>()) where !entryIDs.contains(entry.id) {
                let copy = TimeEntry(
                    id: entry.id,
                    category: entry.category.flatMap { categoriesByID[$0.id] },
                    linkedPlan: entry.linkedPlan.flatMap { plansByID[$0.id] },
                    startTs: entry.startTs,
                    endTs: entry.endTs,
                    notes: entry.notes
                )
                destination.insert(copy)
                entryIDs.insert(copy.id)
            }

            var memosByID = Dictionary(
                uniqueKeysWithValues: try destination.fetch(FetchDescriptor<Memo>())
                    .map { ($0.id, $0) }
            )
            for memo in try source.fetch(FetchDescriptor<Memo>()) where memosByID[memo.id] == nil {
                let copy = Memo(id: memo.id, date: memo.date, text: memo.text, done: memo.done)
                destination.insert(copy)
                memosByID[copy.id] = copy
            }

            var summaries = try destination.fetch(FetchDescriptor<DailySummary>())
            var summaryIDs = Set(summaries.map(\.id))
            for summary in try source.fetch(FetchDescriptor<DailySummary>()) {
                if summaryIDs.contains(summary.id) { continue }
                if let sameSlot = summaries.first(where: {
                    Calendar.current.isDate($0.date, inSameDayAs: summary.date)
                        && $0.kindRaw == summary.kindRaw
                }) {
                    if sameSlot.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       !summary.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        sameSlot.text = summary.text
                    }
                } else {
                    let copy = DailySummary(
                        id: summary.id,
                        date: summary.date,
                        kind: summary.kind,
                        text: summary.text
                    )
                    destination.insert(copy)
                    summaries.append(copy)
                    summaryIDs.insert(copy.id)
                }
            }

            let existingCompletionIDs = Set(
                try destination.fetch(FetchDescriptor<PlanCompletion>()).map(\.id)
            )
            for completion in try source.fetch(FetchDescriptor<PlanCompletion>())
            where !existingCompletionIDs.contains(completion.id) {
                guard let plan = plansByID[completion.planID] else { continue }
                let copy = PlanCompletion(id: completion.id, plan: plan, date: completion.date)
                destination.insert(copy)
            }

            // Only one timer may remain active after divergent stores merge.
            let running = try destination.fetch(FetchDescriptor<TimeEntry>())
                .filter(\.isRunning)
                .sorted { $0.startTs > $1.startTs }
            if let newest = running.first {
                for stale in running.dropFirst() {
                    stale.endTs = max(stale.startTs, newest.startTs)
                }
            }

            try destination.save()
            migrationLogger.notice("Merged legacy records into shared store")
            return true
        } catch {
            migrationLogger.error("Legacy record merge failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    static func migrateStoreFilesIfNeeded(
        from legacyStoreURL: URL,
        to sharedStoreURL: URL,
        fileManager: FileManager = .default
    ) {
        guard fileManager.fileExists(atPath: legacyStoreURL.path),
              legacyStoreURL.standardizedFileURL != sharedStoreURL.standardizedFileURL
        else { return }

        try? fileManager.createDirectory(
            at: sharedStoreURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: sharedStoreURL.path) {
            // WidgetKit can launch the extension before the main app after an
            // install. It may create and seed an empty App Group store before
            // the app gets a chance to migrate the legacy Documents store.
            // Replace only that empty user-data store; never overwrite a
            // shared store that already contains user records.
            replaceEmptySQLiteStoreIfNeeded(
                from: legacyStoreURL,
                to: sharedStoreURL
            )
            return
        }

        for suffix in ["", "-wal"] {
            let source = URL(fileURLWithPath: legacyStoreURL.path + suffix)
            let destination = URL(fileURLWithPath: sharedStoreURL.path + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try? fileManager.copyItem(at: source, to: destination)
        }
    }

    static func replaceEmptySQLiteStoreIfNeeded(
        from legacyStoreURL: URL,
        to sharedStoreURL: URL,
        fileManager: FileManager = .default
    ) {
        let detectedLegacyCount = userRowCount(at: legacyStoreURL)
        let detectedSharedCount = userRowCount(at: sharedStoreURL)
        guard let legacyCount = detectedLegacyCount,
              let sharedCount = detectedSharedCount,
              legacyCount > 0,
              sharedCount == 0
        else { return }
        let emptyBackupURL = sharedStoreURL.deletingLastPathComponent()
            .appendingPathComponent("TimeLog-empty-before-migration-\(UUID().uuidString).sqlite")
        defer { try? fileManager.removeItem(at: emptyBackupURL) }

        // WidgetKit may already have the shared database open. Replacing the
        // file path leaves that process attached to the old inode, so perform
        // an SQLite online backup into the existing database instead.
        guard backupSQLiteStore(from: sharedStoreURL, to: emptyBackupURL) else {
            migrationLogger.error("Migration could not back up empty shared store")
            return
        }
        guard backupSQLiteStore(from: legacyStoreURL, to: sharedStoreURL),
              userRowCount(at: sharedStoreURL) == legacyCount
        else {
            migrationLogger.error("Migration overwrite or verification failed")
            _ = backupSQLiteStore(from: emptyBackupURL, to: sharedStoreURL)
            return
        }
        migrationLogger.notice("Migration completed with \(legacyCount) user rows")
    }

    private static func backupSQLiteStore(
        from sourceURL: URL,
        to destinationURL: URL
    ) -> Bool {
        var source: OpaquePointer?
        var destination: OpaquePointer?
        guard sqlite3_open_v2(
            sourceURL.path,
            &source,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK,
        sqlite3_open_v2(
            destinationURL.path,
            &destination,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK,
        let source,
        let destination
        else {
            if let source { sqlite3_close(source) }
            if let destination { sqlite3_close(destination) }
            return false
        }
        defer {
            sqlite3_close(source)
            sqlite3_close(destination)
        }

        sqlite3_busy_timeout(source, 2_000)
        sqlite3_busy_timeout(destination, 2_000)
        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            return false
        }
        var result = sqlite3_backup_step(backup, -1)
        var retries = 0
        while (result == SQLITE_BUSY || result == SQLITE_LOCKED), retries < 20 {
            Thread.sleep(forTimeInterval: 0.05)
            retries += 1
            result = sqlite3_backup_step(backup, -1)
        }
        let finishResult = sqlite3_backup_finish(backup)
        return result == SQLITE_DONE && finishResult == SQLITE_OK
    }

    private static func userRowCount(at storeURL: URL) -> Int? {
        var database: OpaquePointer?
        guard sqlite3_open_v2(
            storeURL.path,
            &database,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK,
        let database
        else {
            if let database { sqlite3_close(database) }
            return nil
        }
        defer { sqlite3_close(database) }

        var total = 0
        for table in ["ZTIMEENTRY", "ZPLANENTRY", "ZMEMO", "ZDAILYSUMMARY"] {
            var existsStatement: OpaquePointer?
            let existsSQL = "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ? LIMIT 1;"
            guard sqlite3_prepare_v2(database, existsSQL, -1, &existsStatement, nil) == SQLITE_OK else {
                return nil
            }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(existsStatement, 1, table, -1, transient)
            let exists = sqlite3_step(existsStatement) == SQLITE_ROW
            sqlite3_finalize(existsStatement)
            guard exists else { continue }

            var countStatement: OpaquePointer?
            guard sqlite3_prepare_v2(
                database,
                "SELECT COUNT(*) FROM \(table);",
                -1,
                &countStatement,
                nil
            ) == SQLITE_OK
            else { return nil }
            guard sqlite3_step(countStatement) == SQLITE_ROW else {
                sqlite3_finalize(countStatement)
                return nil
            }
            total += Int(sqlite3_column_int64(countStatement, 0))
            sqlite3_finalize(countStatement)
        }
        return total
    }

    static func makeInMemoryForTesting() -> ModelContainer {
        let schema = Schema([Category.self, TimeEntry.self, PlanEntry.self, PlanCompletion.self, Memo.self, DailySummary.self, CalendarSubscription.self, SubscribedTodo.self, PlanScheduleSegment.self, IrregularOccurrence.self, PlanSkippedOccurrence.self, HabitGoal.self, Medal.self, TargetTimeAllocation.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        guard let container = try? ModelContainer(for: schema, configurations: [configuration]) else {
            fatalError("Failed to create in-memory ModelContainer")
        }
        seedDefaultCategoriesIfNeeded(in: container)
        return container
    }

    static func seedDefaultCategoriesIfNeeded(in container: ModelContainer) {
        let context = ModelContext(container)
        let existing = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        guard existing.isEmpty else { return }
        for (index, item) in DefaultCategorySeed.items.enumerated() {
            context.insert(Category(name: item.name, colorHex: item.colorHex, sortOrder: index))
        }
        try? context.save()
    }

    /// Older category deletion code removed the Category row without clearing
    /// optional relationships from TimeEntry and PlanEntry first. SwiftData
    /// traps (rather than returning nil) when one of those dangling links is
    /// read, so repair the two nullable foreign-key columns before opening the
    /// persistent container. Time and todo records themselves are preserved.
    static func repairDanglingCategoryReferences(
        at storeURL: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        guard fileManager.fileExists(atPath: storeURL.path) else { return true }

        var database: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(storeURL.path, &database, flags, nil) == SQLITE_OK,
              let database
        else {
            if let database { sqlite3_close(database) }
            return false
        }
        defer { sqlite3_close(database) }

        sqlite3_busy_timeout(database, 2_000)
        let sql = """
        BEGIN IMMEDIATE;
        UPDATE ZTIMEENTRY
        SET ZCATEGORY = NULL
        WHERE ZCATEGORY IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM ZCATEGORY WHERE ZCATEGORY.Z_PK = ZTIMEENTRY.ZCATEGORY);
        UPDATE ZPLANENTRY
        SET ZCATEGORY = NULL
        WHERE ZCATEGORY IS NOT NULL
          AND NOT EXISTS (SELECT 1 FROM ZCATEGORY WHERE ZCATEGORY.Z_PK = ZPLANENTRY.ZCATEGORY);
        COMMIT;
        """
        var errorMessage: UnsafeMutablePointer<CChar>?
        let succeeded = sqlite3_exec(database, sql, nil, nil, &errorMessage) == SQLITE_OK
        if !succeeded {
            sqlite3_exec(database, "ROLLBACK;", nil, nil, nil)
        }
        if let errorMessage { sqlite3_free(errorMessage) }
        return succeeded
    }
}
