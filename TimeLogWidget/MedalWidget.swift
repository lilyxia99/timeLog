import WidgetKit
import SwiftUI
import SwiftData

struct MedalWidgetItem: Identifiable {
    let id: UUID
    let icon: String
    let title: String
    let goalTitle: String
    let earned: Bool
    let progressText: String
    let fraction: Double
}

struct MedalWidgetEntry: TimelineEntry {
    let date: Date
    let earnedCount: Int
    let totalCount: Int
    /// Most recently earned first, then the closest unearned one.
    let items: [MedalWidgetItem]
    let next: MedalWidgetItem?
}

struct MedalWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> MedalWidgetEntry {
        MedalWidgetEntry(
            date: .now, earnedCount: 3, totalCount: 5,
            items: [
                MedalWidgetItem(id: UUID(), icon: "🔥", title: "连续七天", goalTitle: "每日创作", earned: true, progressText: "7/7", fraction: 1),
                MedalWidgetItem(id: UUID(), icon: "🥇", title: "累计十次", goalTitle: "每日创作", earned: true, progressText: "10/10", fraction: 1)
            ],
            next: MedalWidgetItem(id: UUID(), icon: "💎", title: "连续三十天", goalTitle: "每日创作", earned: false, progressText: "12/30", fraction: 0.4)
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (MedalWidgetEntry) -> Void) {
        completion(build())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<MedalWidgetEntry>) -> Void) {
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now.addingTimeInterval(3600)
        completion(Timeline(entries: [build()], policy: .after(next)))
    }

    private func build() -> MedalWidgetEntry {
        let now = Date.now
        let context = ModelContext(ModelContainerFactory.makeShared())
        let medals = (try? context.fetch(FetchDescriptor<Medal>())) ?? []
        let goals = (try? context.fetch(FetchDescriptor<HabitGoal>())) ?? []
        // Bounded to the history medals are scored over — see `WidgetFetch`.
        let historyDays = MedalService.historyBuckets
        let entries = WidgetFetch.entries(in: context, days: historyDays, endingAt: now)
        let plans = WidgetFetch.plans(in: context)
        let completions = WidgetFetch.completions(in: context, days: historyDays, endingAt: now)
        let goalsByID = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // One history per goal, reused by all of its medals — building it per
        // medal made every widget reload rescan the whole store repeatedly.
        var historyByGoal: [UUID: [HabitGoalTrend.Point]] = [:]
        let states = medals.compactMap { medal -> (Medal, HabitGoal, MedalService.Progress)? in
            guard let goal = goalsByID[medal.goalID] else { return nil }
            let points = historyByGoal[goal.id] ?? {
                let built = MedalService.history(
                    for: goal, endingAt: now, entries: entries, plans: plans, completions: completions
                )
                historyByGoal[goal.id] = built
                return built
            }()
            return (medal, goal, MedalService.progress(for: medal, history: points))
        }

        func item(_ medal: Medal, _ goal: HabitGoal, _ progress: MedalService.Progress) -> MedalWidgetItem {
            MedalWidgetItem(
                id: medal.id,
                icon: medal.icon,
                title: medal.title,
                goalTitle: goal.title,
                earned: progress.earned,
                progressText: progress.text,
                fraction: progress.fraction
            )
        }

        let earned = states
            .filter { $0.2.earned }
            .sorted { ($0.0.earnedAt ?? .distantPast) > ($1.0.earnedAt ?? .distantPast) }
            .map { item($0.0, $0.1, $0.2) }
        let next = states
            .filter { !$0.2.earned }
            .max { $0.2.fraction < $1.2.fraction }
            .map { item($0.0, $0.1, $0.2) }

        return MedalWidgetEntry(
            date: now,
            earnedCount: earned.count,
            totalCount: states.count,
            items: earned,
            next: next
        )
    }
}

struct MedalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: AppGroup.medalWidgetKind, provider: MedalWidgetProvider()) { entry in
            MedalWidgetView(entry: entry)
                .containerBackground(for: .widget) { Color(.systemBackground) }
                .widgetURL(URL(string: "timelog://goals"))
        }
        .configurationDisplayName("奖章")
        .description("已经拿到的奖章，以及下一枚的进度。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct MedalWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: MedalWidgetEntry

    /// How many icons fit on one line without being clipped. Deliberately
    /// conservative: an overflowing row is worse than a "+3" badge.
    private var iconCapacity: Int { family == .systemMedium ? 7 : 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("奖章")
                    .font(.headline)
                Spacer(minLength: 4)
                Text("\(entry.earnedCount)/\(entry.totalCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if entry.totalCount == 0 {
                Text("还没有奖章。在小目标里可以自己定义。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                let shown = Array(entry.items.prefix(iconCapacity))
                let hidden = entry.items.count - shown.count

                HStack(spacing: 4) {
                    ForEach(shown) { medal in
                        Text(medal.icon)
                            .font(.system(size: family == .systemMedium ? 26 : 22))
                            .minimumScaleFactor(0.7)
                    }
                    if hidden > 0 {
                        Text("+\(hidden)")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                    }
                    if shown.isEmpty {
                        Text("还没拿到第一枚")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                // The newest medal's name, only when there is room for it.
                if family == .systemMedium, let newest = entry.items.first {
                    Text("最近：\(newest.title)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 0)

                if let next = entry.next {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(next.icon)
                                .font(.system(size: 13))
                                .opacity(0.4)
                            Text(next.title)
                                .font(.caption2)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            Text(next.progressText)
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: next.fraction)
                            .progressViewStyle(.linear)
                    }
                } else {
                    Text("全部奖章都拿到了 🎉")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
        .padding(family == .systemMedium ? 12 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
