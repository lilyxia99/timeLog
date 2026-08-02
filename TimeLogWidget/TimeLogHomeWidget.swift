import WidgetKit
import SwiftUI
import SwiftData
import AppIntents
import Foundation

struct WidgetTimelineBlock: Identifiable {
    let id: UUID
    let startMin: Int
    let endMin: Int
    let title: String
    let colorHex: String
}

struct TimeLogWidgetEntry: TimelineEntry {
    let date: Date
    let startTs: Date?
    let categoryName: String
    let categoryColorHex: String
    let isRunning: Bool
    let elapsedMs: Double
    let remainingMs: Double
    let remainingEndTs: Date
    let categories: [(id: UUID, name: String, colorHex: String)]
    let lockCategories: [(id: UUID, name: String, colorHex: String)]
    let runningCategoryId: UUID?
    let appearanceRaw: String
    let categoryPage: Int
    let categoryPageCount: Int
    let buttonSizeRaw: String
    let planBlocks: [WidgetTimelineBlock]
    let actualBlocks: [WidgetTimelineBlock]
    /// Resolved from this widget's own configuration.
    var shortcutName: String = ""
}

struct TimeLogWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TimeLogWidgetEntry {
        let now = Date.now
        return TimeLogWidgetEntry(date: now, startTs: nil, categoryName: "未在记录", categoryColorHex: "#8B8F97", isRunning: false, elapsedMs: 0, remainingMs: TrackingService.endOfDay(for: now).timeIntervalSince(now) * 1000, remainingEndTs: TrackingService.endOfDay(for: now), categories: [], lockCategories: [], runningCategoryId: nil, appearanceRaw: AppAppearance.system.rawValue, categoryPage: 0, categoryPageCount: 1, buttonSizeRaw: WidgetButtonSize.medium.rawValue, planBlocks: [], actualBlocks: [])
    }

    func snapshot(for configuration: NoteButtonConfigurationIntent, in context: Context) async -> TimeLogWidgetEntry {
        buildEntry(shortcutName: configuration.effectiveShortcutName)
    }

    func timeline(for configuration: NoteButtonConfigurationIntent, in context: Context) async -> Timeline<TimeLogWidgetEntry> {
        let entry = buildEntry(shortcutName: configuration.effectiveShortcutName)
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 1, to: .now) ?? .now.addingTimeInterval(60)
        return Timeline(entries: [entry], policy: .after(nextUpdate))
    }

    private func buildEntry(shortcutName: String = "") -> TimeLogWidgetEntry {
        let now = Date.now
        // SwiftData is the source of truth for the timer anchor. A very short
        // optimistic snapshot is allowed only while an App Intent is saving;
        // process-restored widgets always reconcile with the database.
        let cachedSnapshot = WidgetSnapshotStore.load()
        let databaseData = loadDataFromDatabase(now: now)
        let databaseSnapshot = databaseData.snapshot
        let snapshot = WidgetSnapshotStore.preferredSnapshot(
            cached: cachedSnapshot,
            database: databaseSnapshot,
            now: now
        )
        let categories = snapshot.categories
        let layout = WidgetStylePreferences.layout(allCategoryIDs: categories.map(\.id))
        let categoriesByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let displayedCategories = layout.pageIDs.compactMap { id -> (id: UUID, name: String, colorHex: String)? in
            guard let category = categoriesByID[id] else { return nil }
            return (category.id, category.name, category.colorHex)
        }
        let lockCategories = WidgetStylePreferences.lockScreenIDs(allCategoryIDs: categories.map(\.id))
            .compactMap { id -> (id: UUID, name: String, colorHex: String)? in
                guard let category = categoriesByID[id] else { return nil }
                return (category.id, category.name, category.colorHex)
            }
        let remainingEndTs = TrackingService.endOfDay(for: now)
        let runningStartTs = snapshot.runningStartTs

        return TimeLogWidgetEntry(
            date: now,
            startTs: runningStartTs,
            categoryName: snapshot.runningCategoryName ?? "未在记录",
            categoryColorHex: snapshot.runningCategoryColorHex ?? "#8B8F97",
            isRunning: runningStartTs != nil,
            elapsedMs: runningStartTs.map { now.timeIntervalSince($0) * 1000 } ?? 0,
            remainingMs: remainingEndTs.timeIntervalSince(now) * 1000,
            remainingEndTs: remainingEndTs,
            categories: displayedCategories,
            lockCategories: lockCategories,
            runningCategoryId: snapshot.runningCategoryID,
            appearanceRaw: UserDefaults(suiteName: AppGroup.id)?.string(forKey: "appAppearance") ?? AppAppearance.system.rawValue,
            categoryPage: layout.currentPage,
            categoryPageCount: layout.pageCount,
            buttonSizeRaw: layout.buttonSize.rawValue,
            planBlocks: databaseData.planBlocks,
            actualBlocks: databaseData.actualBlocks,
            shortcutName: shortcutName
        )
    }

    private func loadDataFromDatabase(now: Date) -> (
        snapshot: WidgetSnapshot,
        planBlocks: [WidgetTimelineBlock],
        actualBlocks: [WidgetTimelineBlock]
    ) {
        let container = ModelContainerFactory.makeShared()
        let modelContext = ModelContext(container)
        let snapshot = WidgetRefresher.makeWidgetSnapshot(context: modelContext, now: now)
        WidgetSnapshotStore.save(snapshot)

        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(86_400)
        let plans = ((try? modelContext.fetch(FetchDescriptor<PlanEntry>())) ?? [])
            .filter { PlanRecurrence.occurs($0, on: now, calendar: calendar) }
            .sorted { $0.startMin < $1.startMin }
            .map { plan in
                WidgetTimelineBlock(
                    id: plan.id,
                    startMin: plan.startMin,
                    endMin: plan.endMin,
                    title: plan.todo.isEmpty ? (plan.category?.name ?? "计划") : plan.todo,
                    colorHex: plan.category?.colorHex ?? "#8B8F97"
                )
            }

        let entries = ((try? modelContext.fetch(FetchDescriptor<TimeEntry>())) ?? [])
            .filter { entry in
                entry.startTs < dayEnd && (entry.endTs ?? now) > dayStart
            }
            .sorted { $0.startTs < $1.startTs }
            .compactMap { entry -> WidgetTimelineBlock? in
                let clippedStart = max(entry.startTs, dayStart)
                let clippedEnd = min(entry.endTs ?? now, dayEnd)
                guard clippedEnd > clippedStart else { return nil }
                let startMin = calendar.dateComponents([.minute], from: dayStart, to: clippedStart).minute ?? 0
                let endMin = calendar.dateComponents([.minute], from: dayStart, to: clippedEnd).minute ?? 0
                return WidgetTimelineBlock(
                    id: entry.id,
                    startMin: startMin,
                    endMin: max(startMin + 1, endMin),
                    title: entry.category?.name ?? "未分类",
                    colorHex: entry.category?.colorHex ?? "#8B8F97"
                )
            }
        return (snapshot, plans, entries)
    }
}

struct TimeLogHomeWidget: Widget {
    let kind = AppGroup.homeWidgetKind

    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: kind,
            intent: NoteButtonConfigurationIntent.self,
            provider: TimeLogWidgetProvider()
        ) { entry in
            TimeLogWidgetView(entry: entry)
        }
        .configurationDisplayName("TimeLog")
        .description("显示当前计时；大号组件同时显示今天的计划与变化。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
