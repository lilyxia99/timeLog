import WidgetKit
import SwiftUI
import SwiftData
import AppIntents

struct HabitGoalWidgetEntry: TimelineEntry {
    let date: Date
    let goalID: String
    let title: String
    let subtitle: String
    let colorHex: String
    let cells: [Bool?]
    let todayCellIndex: Int?
    let compactCells: [Bool?]
    let compactRangeTitle: String
    let displayedMonthTitle: String
    let showsProgress: Bool
    let showsProgressAndHeatmap: Bool
    let completionScore: String
    let completionLabel: String
    let progressFraction: Double
    let summary: String
    /// One bar per period for the trend layout: value against its target.
    var trend: [HabitGoalWidgetBar] = []
    var showsTrend: Bool = false
    var trendUnit: String = "分"
    var trendTarget: Int = 0
    var trendSummary: String = ""
}

/// A single trend bar, flattened out of `HabitGoalTrend.Point` so the timeline
/// entry stays a plain value type.
struct HabitGoalWidgetBar: Identifiable {
    let id: Int
    let value: Int
    let met: Bool
}

struct HabitGoalWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> HabitGoalWidgetEntry {
        HabitGoalWidgetEntry(date: .now, goalID: "", title: "每日创作", subtitle: "写一点也很好", colorHex: "#F44F72", cells: Array(repeating: false, count: 35), todayCellIndex: 20, compactCells: Array(repeating: false, count: 91), compactRangeTitle: "近三个月", displayedMonthTitle: "本月", showsProgress: false, showsProgressAndHeatmap: false, completionScore: "", completionLabel: "", progressFraction: 0, summary: "近30:平均32分/天")
    }

    func snapshot(for configuration: HabitGoalWidgetConfigurationIntent, in context: Context) async -> HabitGoalWidgetEntry {
        makeEntry(goalID: configuration.goal?.id, range: configuration.range, displayMode: configuration.displayMode)
    }

    func timeline(for configuration: HabitGoalWidgetConfigurationIntent, in context: Context) async -> Timeline<HabitGoalWidgetEntry> {
        let entry = makeEntry(goalID: configuration.goal?.id, range: configuration.range, displayMode: configuration.displayMode)
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: .now) ?? .now.addingTimeInterval(3600)
        return Timeline(entries: [entry], policy: .after(next))
    }

    private func makeEntry(goalID: UUID?, range: HabitGoalWidgetRange, displayMode: HabitGoalWidgetDisplayMode) -> HabitGoalWidgetEntry {
        let now = Date.now
        let context = ModelContext(ModelContainerFactory.makeShared())
        let goals = (try? context.fetch(FetchDescriptor<HabitGoal>())) ?? []
        // Never fall back to `goals.first`: an unresolvable or stale widget
        // configuration then made every widget render the same first goal.
        guard let goalID,
              let goal = goals.first(where: { $0.id == goalID })
        else {
            return HabitGoalWidgetEntry(
                date: now, goalID: goalID?.uuidString ?? "", title: "重新选择目标",
                subtitle: "长按此组件并选择目标", colorHex: "#8B8F97",
                cells: Array(repeating: nil, count: 35), todayCellIndex: nil,
                compactCells: [], compactRangeTitle: "", displayedMonthTitle: "",
                showsProgress: false, showsProgressAndHeatmap: false,
                completionScore: "", completionLabel: "", progressFraction: 0, summary: ""
            )
        }
        let category = ((try? context.fetch(FetchDescriptor<Category>())) ?? []).first(where: { $0.id == goal.categoryID })
        let goalColorHex = goal.customColorHex ?? category?.colorHex ?? "#8B8F97"
        // Bounded: a widget cannot afford to load the whole store — see
        // `WidgetFetch`. A year covers the widest heatmap this widget draws.
        let historyDays = 400
        let entries = WidgetFetch.entries(in: context, days: historyDays, endingAt: now)
        let plans = WidgetFetch.plans(in: context)
        let completions = WidgetFetch.completions(in: context, days: historyDays, endingAt: now)
        let calendar = Calendar.current
        let displayMonth = HabitGoalWidgetPaging.displayMonth(for: goal.id.uuidString, now: now, calendar: calendar)
        let interval = calendar.dateInterval(of: .month, for: displayMonth)!
        let leading = (calendar.component(.weekday, from: interval.start) + 5) % 7
        let count = calendar.range(of: .day, in: .month, for: displayMonth)!.count
        var cells: [Bool?] = Array(repeating: nil, count: leading)
        let monthDates: [Date] = (1...count).compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
        let monthEntries = entries.filter { ($0.endTs ?? now) > interval.start && $0.startTs < interval.end }
        cells += monthDates.map { day -> Bool? in
            guard HabitGoalService.isActiveDay(goal, on: day) else { return nil }
            return day <= now ? HabitGoalService.isMet(goal, on: day, entries: monthEntries, plans: plans, completions: completions) : false
        }
        cells += Array(repeating: nil, count: max(0, 35 - cells.count))
        let compactDays: Int
        switch range {
        case .month: compactDays = 30
        case .threeMonths: compactDays = 91
        case .year: compactDays = 365
        }
        let compactStart = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -(compactDays - 1), to: now) ?? now)
        let compactDates: [Date] = (0..<compactDays).compactMap { calendar.date(byAdding: .day, value: $0, to: compactStart) }
        // Narrowed once rather than rescanned for each of up to 365 cells.
        let windowStart = min(compactStart, interval.start)
        let recentEntries = entries.filter { ($0.endTs ?? now) > windowStart }
        let compactCells: [Bool?] = compactDates.map { day -> Bool? in
            guard HabitGoalService.isActiveDay(goal, on: day) else { return nil }
            return day <= now ? HabitGoalService.isMet(goal, on: day, entries: recentEntries, plans: plans, completions: completions) : false
        }
        let average = HabitGoalService.averageDailyMinutes(for: goal, endingAt: now, entries: entries)
        let completionReference = calendar.isDate(displayMonth, equalTo: now, toGranularity: .month) ? now : displayMonth
        let completionScore = "\(HabitGoalService.completionCount(for: goal, containing: completionReference, plans: plans, completions: completions))/\(goal.targetMinutes)"
        let completionLabel: String
        if goal.completionEveryN > 1 {
            completionLabel = "每\(goal.completionEveryN)\(goal.completionPeriod.title)完成"
        } else {
            switch goal.completionPeriod { case .day: completionLabel = "今日完成"; case .week: completionLabel = "本周完成"; case .month: completionLabel = "本月完成" }
        }
        let timeScore: String
        let timeLabel: String
        let progressFraction: Double
        switch goal.kind {
        case .monthlyTotal:
            let current = HabitGoalService.monthlyMinutes(for: goal, monthContaining: displayMonth, entries: entries)
            timeScore = "\(current)/\(goal.targetMinutes)分"
            timeLabel = "本月时长"
            progressFraction = min(1, Double(current) / Double(max(1, goal.targetMinutes)))
        case .dailyMinimum, .dailyMaximum, .weeklyDayMinimum:
            let current = HabitGoalService.minutes(for: goal, on: now, entries: entries)
            timeScore = "\(current)/\(goal.targetMinutes)分"
            timeLabel = "今日时长"
            progressFraction = min(1, Double(current) / Double(max(1, goal.targetMinutes)))
        case .monthlyCompletionCount:
            timeScore = completionScore
            timeLabel = completionLabel
            let current = HabitGoalService.completionCount(for: goal, containing: completionReference, plans: plans, completions: completions)
            progressFraction = min(1, Double(current) / Double(max(1, goal.targetMinutes)))
        }
        let trendPoints = HabitGoalTrend.series(
            for: goal, endingAt: now, buckets: 12,
            entries: entries, plans: plans, completions: completions, calendar: calendar
        )
        let trendSummary = HabitGoalTrend.summary(trendPoints)
        let trendUnit = HabitGoalTrend.countsCompletions(goal) ? "次" : "分"

        return HabitGoalWidgetEntry(
            date: now, goalID: goal.id.uuidString, title: goal.title, subtitle: goal.subtitle, colorHex: goalColorHex,
            cells: cells,
            todayCellIndex: calendar.isDate(displayMonth, equalTo: now, toGranularity: .month) ? leading + calendar.component(.day, from: now) - 1 : nil,
            compactCells: compactCells,
            compactRangeTitle: range == .month ? "近一个月" : (range == .year ? "近一年" : "近三个月"),
            displayedMonthTitle: displayMonth.formatted(.dateTime.year().month(.abbreviated)),
            showsProgress: goal.kind == .monthlyCompletionCount || displayMode == .progress || displayMode == .progressAndHeatmap,
            showsProgressAndHeatmap: displayMode == .progressAndHeatmap,
            completionScore: goal.kind == .monthlyCompletionCount ? completionScore : timeScore,
            completionLabel: goal.kind == .monthlyCompletionCount ? completionLabel : timeLabel,
            progressFraction: progressFraction,
            summary: "近30:平均\(average)分/天",
            trend: trendPoints.enumerated().map { index, point in
                HabitGoalWidgetBar(id: index, value: point.value, met: point.met)
            },
            showsTrend: displayMode == .trend,
            trendUnit: trendUnit,
            trendTarget: goal.targetMinutes,
            trendSummary: "平均\(trendSummary.average)\(trendUnit) · 达成\(trendSummary.metCount)/\(trendSummary.total)"
        )
    }
}

struct HabitGoalWidget: Widget {
    let kind = AppGroup.goalWidgetKind
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: HabitGoalWidgetConfigurationIntent.self, provider: HabitGoalWidgetProvider()) { entry in
            HabitGoalWidgetView(entry: entry)
                .widgetURL(URL(string: "timelog://goals"))
        }
        .configurationDisplayName("一个小目标")
        .description("显示一个目标的热力图、进度或趋势。长按可切换显示方式。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct HabitGoalWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HabitGoalWidgetEntry

    var body: some View {
        if entry.showsTrend {
            GoalTrendWidgetView(entry: entry, family: family)
                .containerBackground(for: .widget) { Color(.systemBackground) }
        } else if family == .systemSmall && entry.showsProgress {
            SmallGoalProgress(title: entry.title, score: entry.completionScore, fraction: entry.progressFraction, color: Color(hex: entry.colorHex))
                .containerBackground(for: .widget) { Color(.systemBackground) }
        } else if family == .systemMedium && entry.showsProgressAndHeatmap {
            MediumGoalProgressAndHeatmap(entry: entry)
                .containerBackground(for: .widget) { Color(.systemBackground) }
        } else {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.title).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                if family == .systemMedium && !entry.showsProgress {
                    Text(entry.compactRangeTitle).font(.caption2).foregroundStyle(.secondary)
                }
            }
            if family == .systemSmall {
                HStack {
                    Button(intent: PreviousHabitGoalWidgetMonthIntent(goalID: entry.goalID)) {
                        Image(systemName: "chevron.left").font(.caption.bold())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Text(entry.displayedMonthTitle).font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Button(intent: NextHabitGoalWidgetMonthIntent(goalID: entry.goalID)) {
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                    .buttonStyle(.plain)
                }
            }
            if entry.showsProgress {
                Spacer(minLength: 0)
                HStack(alignment: .lastTextBaseline, spacing: 5) {
                    Text(entry.completionScore).font(.system(size: family == .systemMedium ? 40 : 32, weight: .bold, design: .rounded))
                    Text(entry.completionLabel).font(.caption).foregroundStyle(.secondary)
                }
                .foregroundStyle(Color(hex: entry.colorHex))
                Spacer(minLength: 0)
            } else if family == .systemMedium {
                VStack(alignment: .leading, spacing: 3) {
                    CompactGoalHeatmap(cells: entry.compactCells, color: Color(hex: entry.colorHex), todayIndex: entry.compactCells.count - 1)
                    Text(entry.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            } else {
                if !entry.subtitle.isEmpty { Text(entry.subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                    ForEach(Array(entry.cells.enumerated()), id: \.offset) { index, met in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(
                                met == true ? Color(hex: entry.colorHex)
                                    : (index == entry.todayCellIndex
                                        ? Color(hex: entry.colorHex).opacity(0.24)
                                        : Color.secondary.opacity(met == nil ? 0 : 0.16))
                            )
                            .overlay {
                                if index == entry.todayCellIndex {
                                    RoundedRectangle(cornerRadius: 2).stroke(Color(hex: entry.colorHex).opacity(0.9), lineWidth: 1.2)
                                    Text("今").font(.system(size: 7, weight: .bold)).foregroundStyle(met == true ? Color.white : Color(hex: entry.colorHex))
                                }
                            }
                            .aspectRatio(1, contentMode: .fit)
                    }
                }
            }
            Spacer(minLength: 0)
            if !entry.showsProgress && family != .systemMedium {
                Text(entry.summary).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 8)
        .containerBackground(for: .widget) { Color(.systemBackground) }
        }
    }
}

/// Bars drawn by hand rather than with Swift Charts: a widget this small only
/// needs the shape of the run, and hand-drawn bars keep the layout predictable
/// at both sizes.
private struct GoalTrendWidgetView: View {
    let entry: HabitGoalWidgetEntry
    let family: WidgetFamily

    var body: some View {
        let color = Color(hex: entry.colorHex)
        let peak = max(entry.trendTarget, entry.trend.map(\.value).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.title).font(.headline).lineLimit(1)
                Spacer(minLength: 6)
                Text("趋势").font(.caption2).foregroundStyle(.secondary)
            }

            if entry.trend.isEmpty {
                Text("还没有可以统计的周期")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { geo in
                    ZStack(alignment: .bottomLeading) {
                        HStack(alignment: .bottom, spacing: family == .systemSmall ? 2 : 4) {
                            ForEach(entry.trend) { bar in
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(bar.met ? color : color.opacity(0.28))
                                    .frame(
                                        height: max(1, geo.size.height * CGFloat(bar.value) / CGFloat(peak))
                                    )
                                    .frame(maxWidth: .infinity)
                            }
                        }
                        // The target line is what makes a bar readable as
                        // met or missed at a glance.
                        Rectangle()
                            .fill(Color.secondary.opacity(0.55))
                            .frame(height: 1)
                            .offset(y: -geo.size.height * CGFloat(entry.trendTarget) / CGFloat(peak))
                    }
                    .frame(height: geo.size.height, alignment: .bottom)
                }

                Text(entry.trendSummary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .padding(8)
    }
}

private struct MediumGoalProgressAndHeatmap: View {
    let entry: HabitGoalWidgetEntry

    var body: some View {
        let color = Color(hex: entry.colorHex)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(entry.title).font(.headline).lineLimit(1)
                Spacer(minLength: 6)
                Text(entry.summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 9)
                    Circle()
                        .trim(from: 0, to: min(1, max(0, entry.progressFraction)))
                        .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text(entry.completionScore)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .foregroundStyle(color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.42)
                        .padding(.horizontal, 13)
                }
                .frame(width: 82, height: 82)

                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.compactRangeTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    CompactGoalHeatmap(
                        cells: entry.compactCells,
                        color: color,
                        todayIndex: entry.compactCells.count - 1,
                        height: 64
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .padding(10)
    }
}

/// The small family has too little vertical room for a title plus a progress
/// label. Keep it deliberately single-purpose: ring and exact score only.
private struct SmallGoalProgress: View {
    let title: String
    let score: String
    let fraction: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
            Spacer(minLength: 0)
            ZStack {
                Circle().stroke(Color.secondary.opacity(0.15), lineWidth: 11)
                Circle()
                    .trim(from: 0, to: min(1, max(0, fraction)))
                    .stroke(color, style: StrokeStyle(lineWidth: 11, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(score)
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.38)
                    .padding(.horizontal, 18)
            }
            .frame(maxWidth: .infinity)
            Spacer(minLength: 0)
        }
        .padding(12)
    }
}

private struct CompactGoalHeatmap: View {
    let cells: [Bool?]
    let color: Color
    let todayIndex: Int
    var height: CGFloat = 42

    private var weeks: [[Bool?]] {
        stride(from: 0, to: cells.count, by: 7).map { start in
            Array(cells[start..<min(start + 7, cells.count)])
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let spacing: CGFloat = 1.5
            let maximumDiameter: CGFloat = weeks.count <= 14 ? 9 : 5
            let widthLimit = (proxy.size.width - CGFloat(max(0, weeks.count - 1)) * spacing) / CGFloat(max(1, weeks.count))
            let heightLimit = (proxy.size.height - 6 * spacing) / 7
            let diameter = min(maximumDiameter, max(2, min(widthLimit, heightLimit)))
            HStack(alignment: .top, spacing: spacing) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { weekIndex, week in
                    VStack(spacing: spacing) {
                        ForEach(Array(week.enumerated()), id: \.offset) { dayIndex, met in
                            Circle()
                                .fill(
                                    met == true ? color
                                        : (weekIndex * 7 + dayIndex == todayIndex
                                            ? color.opacity(0.32)
                                            : Color.secondary.opacity(met == nil ? 0 : 0.15))
                                )
                                .overlay {
                                    if weekIndex * 7 + dayIndex == todayIndex {
                                        Circle().stroke(color, lineWidth: 1)
                                    }
                                }
                                .frame(width: diameter, height: diameter)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entryLabel) 热力图")
    }

    private var entryLabel: String { "目标达成" }
}
