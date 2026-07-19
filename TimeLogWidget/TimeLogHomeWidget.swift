import WidgetKit
import SwiftUI
import SwiftData
import Foundation

struct TimeLogWidgetEntry: TimelineEntry {
    let date: Date
    let categoryName: String
    let categoryColorHex: String
    let isRunning: Bool
    let elapsedMs: Double
    let remainingMs: Double
    let categories: [(id: UUID, name: String, colorHex: String)]
}

struct TimeLogWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> TimeLogWidgetEntry {
        TimeLogWidgetEntry(date: .now, categoryName: "未在记录", categoryColorHex: "#8B8F97", isRunning: false, elapsedMs: 0, remainingMs: 86_400_000, categories: [])
    }

    func getSnapshot(in context: Context, completion: @escaping (TimeLogWidgetEntry) -> Void) {
        completion(buildEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TimeLogWidgetEntry>) -> Void) {
        let entry = buildEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 1, to: .now) ?? .now.addingTimeInterval(60)
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func buildEntry() -> TimeLogWidgetEntry {
        let container = ModelContainerFactory.makeShared()
        let modelContext = ModelContext(container)
        let categories = (try? modelContext.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        let running = TrackingService.runningEntry(in: modelContext)
        let remaining = TrackingService.remainingMs(for: .now, in: modelContext)

        return TimeLogWidgetEntry(
            date: .now,
            categoryName: running?.category?.name ?? "未在记录",
            categoryColorHex: running?.category?.colorHex ?? "#8B8F97",
            isRunning: running != nil,
            elapsedMs: running.map { Date.now.timeIntervalSince($0.startTs) * 1000 } ?? 0,
            remainingMs: remaining,
            categories: categories.map { ($0.id, $0.name, $0.colorHex) }
        )
    }
}

struct TimeLogHomeWidget: Widget {
    let kind = "TimeLogHomeWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TimeLogWidgetProvider()) { entry in
            TimeLogWidgetView(entry: entry)
        }
        .configurationDisplayName("TimeLog")
        .description("显示当前分类与已用时长，点击分类直接切换记录。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
