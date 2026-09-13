import WidgetKit
import SwiftUI
import SwiftData
import AppIntents
import Foundation

// MARK: - Shared row models

struct WidgetTodoRow: Identifiable, Codable {
    enum Kind: Codable {
        case memo
        case plan(dayTimestamp: Double)
        case subscribed
    }

    let id: UUID
    let text: String
    let colorHex: String
    let isDone: Bool
    let kind: Kind
}

struct WidgetNoteRow: Identifiable {
    let id: UUID
    let categoryName: String
    let colorHex: String
    let startText: String
    let endText: String
    let note: String
    /// Used only to interleave summaries with time entries in clock order.
    var sortTs: Date = .distantPast
    /// Summaries read as a titled paragraph rather than a category row.
    var isSummary: Bool = false
}

// MARK: - Waterfall (large): today's notes

struct WaterfallEntry: TimelineEntry {
    let date: Date
    let notes: [WidgetNoteRow]
    let ascending: Bool
    /// Resolved from this widget's own configuration.
    var shortcutName: String = ""
}

struct WaterfallProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WaterfallEntry {
        WaterfallEntry(date: .now, notes: [], ascending: true)
    }

    func snapshot(for configuration: NoteButtonConfigurationIntent, in context: Context) async -> WaterfallEntry {
        build(shortcutName: configuration.effectiveShortcutName)
    }

    func timeline(for configuration: NoteButtonConfigurationIntent, in context: Context) async -> Timeline<WaterfallEntry> {
        let now = Date.now
        let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))
            ?? now.addingTimeInterval(86_400)
        return Timeline(entries: [build(shortcutName: configuration.effectiveShortcutName)], policy: .after(nextDay))
    }

    private func build(shortcutName: String = "") -> WaterfallEntry {
        let now = Date.now
        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: now)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)

        let ascending = UserDefaults(suiteName: AppGroup.id)?
            .object(forKey: "waterfallSortAscending") as? Bool ?? true

        let entries = WidgetFetch.entries(in: context, days: 2, endingAt: now)
            .filter { $0.startTs < dayEnd && ($0.endTs ?? now) > dayStart }
            .filter { !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startTs < $1.startTs }

        var rows = entries.map { entry in
            WidgetNoteRow(
                id: entry.id,
                categoryName: entry.category?.name ?? "未分类",
                colorHex: entry.category?.colorHex ?? "#8B8F97",
                startText: Self.hhmm(entry.startTs, calendar: calendar),
                endText: entry.endTs.map { Self.hhmm($0, calendar: calendar) } ?? "现在",
                note: entry.notes,
                sortTs: entry.startTs
            )
        }

        // The in-app waterfall shows the morning and evening summaries inline;
        // the widget was dropping them, so the day read as incomplete.
        let summaryDefaults = UserDefaults(suiteName: AppGroup.id) ?? .standard
        let summaries = ((try? context.fetch(FetchDescriptor<DailySummary>())) ?? [])
            .filter { calendar.isDate($0.date, inSameDayAs: dayStart) }
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for summary in summaries {
            let ts = DailySummaryPreferences.timestamp(
                for: summary, defaults: summaryDefaults, calendar: calendar
            )
            rows.append(
                WidgetNoteRow(
                    id: summary.id,
                    categoryName: summary.kind.title,
                    colorHex: summary.kind == .morning ? "#F5A623" : "#5B6BE1",
                    startText: Self.hhmm(ts, calendar: calendar),
                    endText: "",
                    note: summary.text,
                    sortTs: ts,
                    isSummary: true
                )
            )
        }
        rows.sort { $0.sortTs < $1.sortTs }
        // Kept oldest-first here; the view picks the visible window so the
        // newest note is always on screen whichever direction is showing.
        return WaterfallEntry(date: now, notes: rows, ascending: ascending, shortcutName: shortcutName)
    }

    private static func hhmm(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

struct TimeLogWaterfallWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: AppGroup.waterfallWidgetKind,
            intent: NoteButtonConfigurationIntent.self,
            provider: WaterfallProvider()
        ) { entry in
            WaterfallWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                // Tapping anywhere opens the matching view in the app.
                .widgetURL(URL(string: "timelog://waterfall"))
        }
        .configurationDisplayName("备注瀑布流")
        .description("今天写下的备注。正序 / 倒序在 App 设置里切换。")
        .supportedFamilies([.systemLarge, .systemExtraLarge])
    }
}

struct WaterfallWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WaterfallEntry

    /// Roughly how many wrapped caption2 lines fit below the header.
    /// Fewer lines fit now that the text is larger and more widely spaced.
    private var lineBudget: Int { family == .systemExtraLarge ? 19 : 12 }
    /// Characters across at the note font in this width.
    private var charsPerLine: Int { family == .systemExtraLarge ? 42 : 27 }

    /// The most recent note, which is drawn a size up so the latest thing
    /// written stands out at a glance.
    private var newestID: UUID? {
        entry.notes.max(by: { $0.sortTs < $1.sortTs })?.id
    }

    /// Notes are never truncated, so the count shown depends on how long they
    /// are: the window is budgeted in rendered lines, anchored to the newest.
    private var visibleNotes: [WidgetNoteRow] {
        WaterfallWindow.visible(
            entry.notes,
            ascending: entry.ascending,
            lineBudget: lineBudget
        ) { row in
            // +1 for the category/time header line above each note.
            WaterfallWindow.estimatedLines(row.note, charsPerLine: charsPerLine) + 1
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("备注瀑布流")
                    .font(.headline)
                Text(entry.ascending ? "正序 ↓" : "倒序 ↑")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                // Runs the user's note Shortcut (which prompts for text without
                // opening the app); falls back to the in-app editor when no
                // shortcut name is configured.
                Link(destination: NoteShortcut.url(shortcutName: entry.shortcutName)) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13, weight: .semibold))
                }
            }

            if entry.notes.isEmpty {
                Text("今天还没有带备注的记录")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(visibleNotes) { row in
                        let isNewest = row.id == newestID
                        HStack(alignment: .top, spacing: 7) {
                            Circle()
                                .fill(Color(hex: row.colorHex))
                                .frame(width: 8, height: 8)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(row.categoryName)
                                        .font(.system(size: 12, weight: .bold))
                                    Text(row.endText.isEmpty ? row.startText : "\(row.startText)–\(row.endText)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                // No line limit: a note wraps to show all of
                                // its text, which is why the window above is
                                // budgeted by lines rather than by row count.
                                Text(row.note)
                                    .font(.system(size: isNewest ? 15 : 13))
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }
}

// MARK: - Todos (medium): plans + memos

struct TodoWidgetEntry: TimelineEntry {
    let date: Date
    let rows: [WidgetTodoRow]
    let doneCount: Int
    let totalCount: Int
    /// First visible row, stepped by the widget's paging buttons.
    let offset: Int
    let titleStyle: TodoWidgetTitleStyle
}

private struct TodoWidgetRowsCache: Codable {
    let dayStart: Date
    let savedAt: Date
    let rows: [WidgetTodoRow]
}

/// Page buttons change only the visible offset, not the underlying rows. Keep
/// those rows in a tiny app-group file so a tap doesn't pay the much larger
/// cost of opening SwiftData and expanding recurring/subscribed todos again.
private enum TodoWidgetRowsCacheStore {
    private static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: AppGroup.id)?
            .appendingPathComponent("todo-widget-rows.json", isDirectory: false)
    }

    static func load(
        for day: Date,
        now: Date,
        calendar: Calendar,
        maximumAge: TimeInterval = 20 * 60
    ) -> [WidgetTodoRow]? {
        guard let url = fileURL,
              let data = try? Data(contentsOf: url),
              let cache = try? JSONDecoder().decode(TodoWidgetRowsCache.self, from: data),
              calendar.isDate(cache.dayStart, inSameDayAs: day),
              now.timeIntervalSince(cache.savedAt) >= 0,
              now.timeIntervalSince(cache.savedAt) <= maximumAge
        else { return nil }
        return cache.rows
    }

    static func save(rows: [WidgetTodoRow], day: Date, now: Date) {
        guard let url = fileURL,
              let data = try? JSONEncoder().encode(
                TodoWidgetRowsCache(dayStart: day, savedAt: now, rows: rows)
              )
        else { return }
        try? data.write(to: url, options: .atomic)
    }
}

struct TodoWidgetProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> TodoWidgetEntry {
        TodoWidgetEntry(date: .now, rows: [], doneCount: 0, totalCount: 0, offset: 0, titleStyle: .wrap)
    }

    func snapshot(
        for configuration: NoteButtonConfigurationIntent,
        in context: Context
    ) async -> TodoWidgetEntry {
        build()
    }

    func timeline(
        for configuration: NoteButtonConfigurationIntent,
        in context: Context
    ) async -> Timeline<TodoWidgetEntry> {
        let now = Date.now
        let nextDay = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: now))
            ?? now.addingTimeInterval(86_400)
        return Timeline(entries: [build()], policy: .after(nextDay))
    }

    private func build() -> TodoWidgetEntry {
        let now = Date.now
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: now)

        if WidgetPaging.isRecentPageRequest(now: now),
           let cachedRows = TodoWidgetRowsCacheStore.load(
            for: day, now: now, calendar: calendar
           ) {
            return makeEntry(rows: cachedRows, now: now)
        }

        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: day)
            ?? day.addingTimeInterval(86_400)
        let dayKey = PlanCompletion.dayKey(for: day, calendar: calendar)

        let skippedDescriptor = FetchDescriptor<PlanSkippedOccurrence>(
            predicate: #Predicate { $0.dayKey == dayKey }
        )
        let irregularDescriptor = FetchDescriptor<IrregularOccurrence>(
            predicate: #Predicate { $0.dayKey == dayKey }
        )
        let skipped = (try? context.fetch(skippedDescriptor)) ?? []
        let irregular = (try? context.fetch(irregularDescriptor)) ?? []

        // Same list the app shows, including "delete just today" — listing a
        // skipped occurrence let the user tick off a todo that no longer exists.
        let plans = PlanDayList.sortedPlans(
            on: day,
            plans: WidgetFetch.plans(in: context),
            skipped: skipped,
            irregular: irregular,
            calendar: calendar
        )
        let memoDescriptor = FetchDescriptor<Memo>(
            predicate: #Predicate { $0.date >= day && $0.date < dayEnd },
            sortBy: [SortDescriptor(\.date)]
        )
        let memos = (try? context.fetch(memoDescriptor)) ?? []
        let completions = WidgetFetch.completions(in: context, days: 2, endingAt: now)
        let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
        let subscribedStartDescriptor = FetchDescriptor<SubscribedTodo>(
            predicate: #Predicate { $0.date >= day && $0.date < dayEnd }
        )
        let spanningDescriptor = FetchDescriptor<SubscribedTodo>(
            predicate: #Predicate { $0.endDate != nil }
        )
        var subscribedByID: [UUID: SubscribedTodo] = [:]
        for todo in ((try? context.fetch(subscribedStartDescriptor)) ?? [])
            + ((try? context.fetch(spanningDescriptor)) ?? []) {
            subscribedByID[todo.id] = todo
        }
        let subscribed = Array(subscribedByID.values)
            .filter { todo in
                let start = calendar.startOfDay(for: todo.date)
                let end = calendar.startOfDay(for: todo.endDate ?? todo.date)
                return day >= start && day <= end
            }
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                if lhs.startMin != rhs.startMin { return lhs.startMin < rhs.startMin }
                return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
            }
        let scheduleSegments = (try? context.fetch(FetchDescriptor<PlanScheduleSegment>())) ?? []

        var rowsByID: [UUID: WidgetTodoRow] = [:]
        var items: [TodoOrdering.Item] = []

        for (index, plan) in plans.enumerated() {
            let done = PlanCompletionService.isDone(plan, on: day, completions: completions)
            let effectiveTimes = IrregularPlanService.times(
                for: plan, on: day, occurrences: irregular, calendar: calendar
            ) ?? PlanSchedule.times(
                for: plan, on: day, segments: scheduleSegments, calendar: calendar
            )
            rowsByID[plan.id] = WidgetTodoRow(
                id: plan.id,
                text: plan.todo.isEmpty ? (plan.category?.name ?? "未分类") : plan.todo,
                colorHex: plan.category?.colorHex ?? "#8B8F97",
                isDone: done,
                kind: .plan(dayTimestamp: day.timeIntervalSince1970)
            )
            items.append(TodoOrdering.Item(
                id: plan.id,
                isDone: done,
                completedAt: PlanCompletionService.completionDate(for: plan, on: day, completions: completions),
                // Pending planned items use their clock position, so imported
                // calendar events can sit among them rather than being
                // appended after every ordinary todo.
                sortKey: Double(effectiveTimes.startMin) + Double(index) / 10_000
            ))
        }
        for (index, memo) in memos.enumerated() {
            rowsByID[memo.id] = WidgetTodoRow(
                id: memo.id,
                text: memo.text.isEmpty ? "（空白待办）" : memo.text,
                colorHex: "#8B8F97",
                isDone: memo.done,
                kind: .memo
            )
            items.append(TodoOrdering.Item(
                id: memo.id,
                isDone: memo.done,
                completedAt: memo.completedAt,
                // Untimed plain memos follow the time-bound list.
                sortKey: 2_000 + Double(index)
            ))
        }
        for (index, todo) in subscribed.enumerated() {
            let color = todo.category?.colorHex
                ?? subscriptions.first(where: { $0.id == todo.subscriptionID })?.colorHex
                ?? "#5B7FBF"
            rowsByID[todo.id] = WidgetTodoRow(
                id: todo.id,
                text: todo.title.isEmpty ? "（无标题日程）" : todo.title,
                colorHex: color,
                isDone: todo.done,
                kind: .subscribed
            )
            items.append(TodoOrdering.Item(
                id: todo.id,
                isDone: todo.done,
                completedAt: todo.completedAt,
                // All-day events lead the day; timed subscribed events use
                // their real start minute, just like plan blocks.
                sortKey: Double(todo.isAllDay ? -1 : todo.startMin) + Double(index) / 10_000
            ))
        }

        let ordered = TodoOrdering.sorted(items).compactMap { rowsByID[$0.id] }
        TodoWidgetRowsCacheStore.save(rows: ordered, day: day, now: now)
        return makeEntry(rows: ordered, now: now)
    }

    private func makeEntry(rows: [WidgetTodoRow], now: Date) -> TodoWidgetEntry {
        WidgetPaging.rememberTodoTotal(rows.count)
        return TodoWidgetEntry(
            date: now,
            rows: rows,
            doneCount: rows.filter(\.isDone).count,
            totalCount: rows.count,
            offset: WidgetPaging.offset(),
            titleStyle: WidgetStylePreferences.todoTitleStyle()
        )
    }
}

struct TimeLogTodoWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: AppGroup.todoWidgetKind,
            intent: NoteButtonConfigurationIntent.self,
            provider: TodoWidgetProvider()
        ) { entry in
            TodoWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                // Tapping anywhere opens the todo list, not the plan overlay.
                .widgetURL(URL(string: "timelog://todos"))
        }
        .configurationDisplayName("今日待办")
        .description("今天的待办与备忘，可直接勾选完成。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TodoWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: TodoWidgetEntry

    /// Wrapped titles reserve a second line. Keep fewer rows in that mode so
    /// the final line and paging controls stay inside every widget family.
    private var visibleCount: Int {
        switch (family, entry.titleStyle) {
        case (.systemSmall, .wrap): return 2
        case (.systemSmall, .truncate): return 3
        case (.systemLarge, .wrap): return 8
        case (.systemLarge, .truncate): return 11
        case (_, .wrap): return 3
        case (_, .truncate): return 5
        }
    }

    private var isSmall: Bool { family == .systemSmall }

    private var page: (rows: [WidgetTodoRow], offset: Int, hasPrevious: Bool, hasNext: Bool) {
        WidgetPaging.page(entry.rows, offset: entry.offset, pageSize: visibleCount)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("今日待办")
                    .font(isSmall ? .caption.bold() : .subheadline.bold())
                if entry.totalCount > 0 {
                    Text("\(entry.doneCount)/\(entry.totalCount)")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            entry.doneCount == entry.totalCount ? Color.green : Color.red,
                            in: Capsule()
                        )
                }
                Spacer()
                // Explicit link to the plan/actual overlay; the widget's own
                // background already opens the todo list.
                if !isSmall {
                    Link(destination: URL(string: "timelog://plan-and-actual")!) {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
            }

            if entry.rows.isEmpty {
                Text("今天没有待办")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let current = page
                ForEach(current.rows) { row in
                    todoRow(row)
                }
                Spacer(minLength: 0)

                if current.hasPrevious || current.hasNext {
                    HStack(spacing: 8) {
                        Text("\(current.offset + 1)–\(current.offset + current.rows.count) / \(entry.rows.count)")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Spacer()
                        pageButton(
                            systemImage: "chevron.up",
                            targetOffset: current.offset - visibleCount,
                            enabled: current.hasPrevious
                        )
                        pageButton(
                            systemImage: "chevron.down",
                            targetOffset: current.offset + visibleCount,
                            enabled: current.hasNext
                        )
                    }
                }
            }
        }
    }

    /// Widgets can't scroll, so paging buttons stand in for it.
    @ViewBuilder
    private func pageButton(systemImage: String, targetOffset: Int, enabled: Bool) -> some View {
        Button(intent: ScrollTodoWidgetIntent(
            targetOffset: targetOffset,
            pageSize: visibleCount,
            total: entry.rows.count
        )) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: .bold))
                // A larger hit target prevents near-miss taps while keeping
                // both controls inside the compact widget footer.
                .frame(width: 38, height: 28)
                .background(Color.secondary.opacity(enabled ? 0.22 : 0.07), in: RoundedRectangle(cornerRadius: 5))
                .foregroundStyle(enabled ? Color.primary : Color.secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func todoRow(_ row: WidgetTodoRow) -> some View {
        HStack(spacing: 6) {
            Button(intent: toggleIntent(for: row)) {
                ZStack {
                    Circle()
                        .strokeBorder(row.isDone ? Color.secondary : Color(hex: row.colorHex), lineWidth: 1.5)
                        .frame(width: 17, height: 17)
                    if row.isDone {
                        Circle().fill(Color.secondary).frame(width: 17, height: 17)
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)

            Text(row.text)
                .font(isSmall || entry.titleStyle == .wrap ? .caption2 : .caption)
                .lineLimit(entry.titleStyle == .wrap ? 2 : 1)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: entry.titleStyle == .wrap)
                .strikethrough(row.isDone)
                .foregroundStyle(row.isDone ? .secondary : .primary)

            Spacer(minLength: 0)
        }
    }

    private func toggleIntent(for row: WidgetTodoRow) -> any AppIntent {
        switch row.kind {
        case .memo:
            return ToggleMemoDoneIntent(memoID: row.id.uuidString)
        case .plan(let dayTimestamp):
            return TogglePlanDoneIntent(planID: row.id.uuidString, dayTimestamp: dayTimestamp)
        case .subscribed:
            return ToggleSubscribedTodoDoneIntent(todoID: row.id.uuidString)
        }
    }
}
