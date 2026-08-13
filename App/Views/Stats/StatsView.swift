import SwiftUI
import SwiftData

private enum StatsMode {
    case pie, waterfall, goals

    var next: StatsMode {
        switch self { case .pie: return .waterfall; case .waterfall: return .goals; case .goals: return .pie }
    }

    var previous: StatsMode {
        switch self { case .pie: return .goals; case .waterfall: return .pie; case .goals: return .waterfall }
    }

    var title: String {
        switch self { case .pie: return "统计"; case .waterfall: return "备注瀑布流"; case .goals: return "一个小目标" }
    }
}

private enum StatsDistributionScope: String, CaseIterable, Identifiable {
    case day
    case monthAverage

    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: return "当天时间分布"
        case .monthAverage: return "当月平均时间分布"
        }
    }
}

private enum WaterfallItem: Identifiable {
    case entry(TimeEntry)
    case summary(DailySummary, timestamp: Date)

    var id: String {
        switch self {
        case .entry(let entry): return "entry-\(entry.id.uuidString)"
        case .summary(let summary, _): return "summary-\(summary.id.uuidString)"
        }
    }

    /// Body text the search runs against.
    var searchText: String {
        switch self {
        case .entry(let entry): return entry.notes
        case .summary(let summary, _): return summary.text
        }
    }

    /// Secondary searchable text — category or summary title.
    var searchSubtitle: String {
        switch self {
        case .entry(let entry): return entry.category?.name ?? ""
        case .summary(let summary, _): return summary.kind.title
        }
    }

    var timestamp: Date {
        switch self {
        case .entry(let entry): return entry.startTs
        case .summary(_, let timestamp): return timestamp
        }
    }
}

struct StatsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @Query private var allSummaries: [DailySummary]

    let reselectSignal: Int
    let openWaterfallSignal: Int
    let openGoalsSignal: Int

    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: StatsMode = .pie
    @State private var distributionScope: StatsDistributionScope = .day
    @State private var cachedMonthAverage: MonthAverageStatsResult?
    /// Read the shared preference synchronously during construction. AppStorage
    /// first renders its default and then reconciles with the suite, which made
    /// an ascending waterfall briefly appear newest-first before flipping.
    @State private var sortAscending: Bool
    @State private var expandedEntryID: UUID?
    @State private var waterfallQuery = ""
    /// How many days back the waterfall has paged in so far.
    @State private var loadedDayCount = StatsView.waterfallPageSize
    @State private var editingEntryID: UUID?
    @State private var waterfallDraftNotes = ""
    @FocusState private var waterfallNotesFocused: Bool
    @FocusState private var searchFocused: Bool

    /// Hidden category ids, persisted across launches as comma-joined UUID strings.
    @AppStorage("statsHiddenCategories") private var hiddenCSV: String = ""
    @AppStorage("statsHideRemaining") private var hideRemaining = false
    /// Legend/pie ordering by time spent, also persisted.
    @AppStorage("statsLegendSortDescending") private var legendSortDescending: Bool = true

    private static let remainingColorHex = "#8B8F97"

    init(reselectSignal: Int = 0, openWaterfallSignal: Int = 0, openGoalsSignal: Int = 0) {
        self.reselectSignal = reselectSignal
        self.openWaterfallSignal = openWaterfallSignal
        self.openGoalsSignal = openGoalsSignal
        let defaults = UserDefaults(suiteName: AppGroup.id)
        _sortAscending = State(initialValue: defaults?.object(forKey: "waterfallSortAscending") as? Bool ?? true)
    }

    private var hiddenIDs: Set<UUID> {
        Set(hiddenCSV.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    private func toggleHidden(_ id: UUID) {
        var ids = hiddenIDs
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        hiddenCSV = ids.map(\.uuidString).joined(separator: ",")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStripView(selectedDay: $selectedDay)
                    .padding(.horizontal)

                switch mode {
                case .pie:
                    pieBody
                case .waterfall:
                    waterfallBody
                case .goals:
                    HabitGoalsView(selectedDay: selectedDay)
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("今天") { selectedDay = Calendar.current.startOfDay(for: .now) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("当天时间分布") { mode = .pie; distributionScope = .day }
                        Button("当月平均时间分布") { mode = .pie; distributionScope = .monthAverage }
                        Button("备注瀑布流") { mode = .waterfall }
                        Button("一个小目标") { mode = .goals }
                    } label: {
                        Image(systemName: "square.grid.2x2")
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    if searchFocused {
                        Button("完成") { searchFocused = false }
                    }
                }
            }
        }
        .onChange(of: reselectSignal) {
            mode = mode.next
        }
        .onChange(of: openWaterfallSignal) { _, signal in
            guard signal > 0 else { return }
            selectedDay = Calendar.current.startOfDay(for: .now)
            mode = .waterfall
        }
        .onChange(of: openGoalsSignal) { _, signal in
            guard signal > 0 else { return }
            selectedDay = Calendar.current.startOfDay(for: .now)
            mode = .goals
        }
        .onAppear {
            DailySummaryStore.ensureSummaries(on: selectedDay, in: context)
            cachedMonthAverage = MonthAverageStats.cached(monthContaining: selectedDay)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 24)
                .onEnded { value in
                    guard let direction = EdgeSwipe.horizontalDirection(value) else { return }
                    let destination = direction < 0 ? mode.next : mode.previous
                    DispatchQueue.main.async { mode = destination }
                }
        )
        .onChange(of: selectedDay) {
            DailySummaryStore.ensureSummaries(on: selectedDay, in: context)
            // Picking a day from the strip re-anchors the window on it, rather
            // than keeping whatever depth was paged in from the previous day.
            loadedDayCount = Self.waterfallPageSize
            cachedMonthAverage = MonthAverageStats.cached(monthContaining: selectedDay)
        }
    }

    // MARK: - Pie

    private struct Slice: Identifiable {
        let id: String
        let color: Color
        let value: Double
        let name: String
    }

    /// Category rows ordered by time spent, per the legend sort toggle.
    private func sortedCategories(using totals: [UUID: Double]) -> [Category] {
        categories.sorted { lhs, rhs in
            let l = totals[lhs.id] ?? 0
            let r = totals[rhs.id] ?? 0
            if l == r { return lhs.sortOrder < rhs.sortOrder }
            return legendSortDescending ? l > r : l < r
        }
    }

    private func slices(
        categories: [Category],
        totals: [UUID: Double],
        remainingMs: Double
    ) -> [Slice] {
        var result: [Slice] = categories.compactMap { category in
            guard !hiddenIDs.contains(category.id), let ms = totals[category.id], ms > 0 else { return nil }
            return Slice(id: category.id.uuidString, color: Color(hex: category.colorHex), value: ms, name: category.name)
        }
        if !hideRemaining {
            result.append(Slice(id: "remaining", color: Color(hex: Self.remainingColorHex), value: remainingMs, name: "剩余时间"))
        }
        return result
    }

    private var pieBody: some View {
        let monthAverage = distributionScope == .monthAverage
            ? (cachedMonthAverage ?? MonthAverageStatsResult(totals: [:], recordedDayCount: 0))
            : MonthAverageStatsResult(totals: [:], recordedDayCount: 0)
        let displayTotals = distributionScope == .day
            ? DayStats.totals(for: selectedDay, entries: allEntries)
            : monthAverage.totals
        let remainingMs = max(0, 86_400_000 - displayTotals.values.reduce(0, +))
        let displayCategories = sortedCategories(using: displayTotals)
        let displaySlices = slices(
            categories: displayCategories,
            totals: displayTotals,
            remainingMs: remainingMs
        )

        return ScrollView {
            VStack(spacing: 12) {
                Picker("统计分支", selection: $distributionScope) {
                    ForEach(StatsDistributionScope.allCases) { scope in
                        Text(scope.title).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if distributionScope == .monthAverage {
                    HStack {
                        Text(cachedMonthAverage == nil
                             ? "尚未计算本月平均"
                             : "按本月全部 \(monthAverage.recordedDayCount) 天计算")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("计算") {
                            cachedMonthAverage = MonthAverageStats.recalculateAndCache(
                                monthContaining: selectedDay, entries: allEntries
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal)
                }

                HStack {
                    Spacer()
                    Button {
                        legendSortDescending.toggle()
                    } label: {
                        Text(legendSortDescending ? "时长降序 ↓" : "时长升序 ↑")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color(.systemGray5))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal)

                DonutChart(slices: displaySlices.map {
                    DonutChart.Slice(id: $0.id, color: $0.color, value: $0.value, name: $0.name)
                })
                .frame(height: 260)
                .padding(.horizontal, 4)

                VStack(spacing: 0) {
                    ForEach(displayCategories) { category in
                        legendRow(
                            id: category.id,
                            color: Color(hex: category.colorHex),
                            name: category.name,
                            ms: displayTotals[category.id] ?? 0,
                            hidden: hiddenIDs.contains(category.id),
                            togglable: true
                        )
                    }
                    legendRow(
                        id: nil,
                        color: Color(hex: Self.remainingColorHex),
                        name: "剩余时间",
                        ms: remainingMs,
                        hidden: hideRemaining,
                        togglable: true
                    )
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 16)
        }
    }

    private func legendRow(id: UUID?, color: Color, name: String, ms: Double, hidden: Bool, togglable: Bool) -> some View {
        Button {
            guard togglable else { return }
            if let id {
                toggleHidden(id)
            } else {
                hideRemaining.toggle()
            }
        } label: {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(name)
                    .font(.subheadline)
                Spacer()
                Text(TimeFormatting.fmtDur(ms))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text(String(format: "%.1f%%", ms / 86_400_000 * 100))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 9)
            .background(color.opacity(hidden ? 0.04 : 0.12), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .opacity(hidden ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(!togglable)
        .padding(.vertical, 2)
    }

    // MARK: - Waterfall

    /// Everything the waterfall can show in the currently loaded date window.
    /// Filtering before mapping avoids rebuilding the user's entire history
    /// just to open the initial seven-day feed.
    private var allWaterfallItems: [WaterfallItem] {
        guard let oldestDay = waterfallDays.min(),
              let end = Calendar.current.date(byAdding: .day, value: 1, to: selectedDay)
        else { return [] }
        var items = allEntries
            .filter { $0.startTs >= oldestDay && $0.startTs < end }
            .filter { !$0.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map(WaterfallItem.entry)
        items.append(contentsOf: allSummaries.compactMap { summary in
            guard !summary.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            let timestamp = DailySummaryPreferences.timestamp(for: summary)
            guard timestamp >= oldestDay && timestamp < end else { return nil }
            return .summary(summary, timestamp: timestamp)
        })
        return items
    }

    /// The loaded window: `selectedDay` and however many days back have been
    /// paged in so far.
    private var waterfallDays: [Date] {
        NoteFeed.days(endingAt: selectedDay, count: loadedDayCount)
    }

    /// Laid-out feed for the current window, honouring sort order and search.
    private func waterfallFeed(from source: [WaterfallItem]) -> [NoteFeed.Item] {
        let notes = source.enumerated().map { index, item in
            NoteFeed.Note(
                index: index,
                timestamp: item.timestamp,
                text: item.searchText,
                subtitle: item.searchSubtitle
            )
        }
        return NoteFeed.items(
            notes: notes,
            days: waterfallDays,
            ascending: sortAscending,
            query: waterfallQuery
        )
    }

    private func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    static let waterfallPageSize = 7
    private var waterfallTopAnchorID: String { "waterfall-top" }
    private var waterfallNewestAnchorID: String { "waterfall-newest" }
    private var waterfallLoadMoreID: String { "waterfall-more" }

    private func waterfallDayHeader(_ day: Date) -> some View {
        HStack(spacing: 6) {
            Text(day.formatted(date: .abbreviated, time: .omitted))
                .font(.caption.bold())
            if Calendar.current.isDateInToday(day) {
                Text("今天")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.accentColor, in: Capsule())
            }
            Rectangle()
                .fill(Color(.separator))
                .frame(height: 0.5)
        }
        .padding(.top, 4)
    }

    /// Opening the waterfall always lands on the newest note, whichever
    /// direction it is sorted in: bottom when ascending, top when descending.
    private func scrollToNewest(_ proxy: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            withAnimation(.none) {
                // Ascending puts the newest note last, descending puts it first.
                proxy.scrollTo(
                    sortAscending ? waterfallNewestAnchorID : waterfallTopAnchorID,
                    anchor: sortAscending ? .bottom : .top
                )
            }
        }
    }

    private var waterfallBody: some View {
        // These are deliberately captured once per body evaluation. Previously
        // every visible row called `waterfallItem(at:)`, which rebuilt the
        // source list repeatedly and made opening the view feel delayed.
        let source = allWaterfallItems
        let feed = waterfallFeed(from: source)
        return VStack(spacing: 0) {
            HStack {
                Text("备注瀑布流（单击展开 · 双击编辑）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    var transaction = Transaction()
                    transaction.animation = nil
                    withTransaction(transaction) {
                        sortAscending.toggle()
                    }
                    UserDefaults(suiteName: AppGroup.id)?.set(sortAscending, forKey: "waterfallSortAscending")
                    WidgetRefresher.reloadWidgetTimelines()
                } label: {
                    Text(sortAscending ? "时间正序 ↓" : "时间倒序 ↑")
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color(.systemGray5))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索备注…", text: $waterfallQuery)
                    .font(.caption)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit { searchFocused = false }
                if !waterfallQuery.isEmpty {
                    Button {
                        waterfallQuery = ""
                        searchFocused = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(.systemGray6), in: Capsule())
            .padding(.horizontal)
            .padding(.bottom, 6)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        Color.clear.frame(height: 1).id(waterfallTopAnchorID)

                        if sortAscending {
                            waterfallLoadMoreButton
                        }

                        ForEach(Array(feed.enumerated()), id: \.offset) { _, feedItem in
                            switch feedItem {
                            case .dayHeader(let headerDay):
                                waterfallDayHeader(headerDay)
                            case .note(let index, _, _):
                                if source.indices.contains(index) {
                                    let item = source[index]
                                    switch item {
                                    case .entry(let entry):
                                        waterfallEntryRow(entry)
                                    case .summary(let summary, let timestamp):
                                        DailySummaryEditorRow(summary: summary, timestamp: timestamp)
                                    }
                                }
                            }
                        }

                        if feed.isEmpty {
                            Text(waterfallQuery.isEmpty ? "这几天还没有带备注的记录" : "没有匹配的备注")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.top, 24)
                        }

                        if !sortAscending {
                            waterfallLoadMoreButton
                        }

                        Color.clear.frame(height: 1).id(waterfallNewestAnchorID)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 12)
                }
                // Dragging the list puts the search keyboard away, the way
                // every other iOS search field behaves.
                .scrollDismissesKeyboard(.immediately)
                // Do not let LazyVStack reconcile a descending set of rows
                // with an ascending one for a frame; it is a fresh order.
                .id(sortAscending)
                .onAppear { scrollToNewest(proxy) }
                .onChange(of: sortAscending) { scrollToNewest(proxy) }
                .onChange(of: openWaterfallSignal) { scrollToNewest(proxy) }
            }
        }
        // Tapping anywhere off the search field dismisses it. On the background
        // only — a `.all` gesture over the whole view would swallow taps meant
        // for the rows and their own note editors.
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture { searchFocused = false }
        )
        .onChange(of: waterfallNotesFocused) { _, focused in
            if !focused { commitWaterfallNotes() }
        }
    }

    /// The earlier end is top in chronological order and bottom in reverse
    /// chronological order. Keep pagination physically adjacent to that end.
    private var waterfallLoadMoreButton: some View {
        Button {
            loadedDayCount += Self.waterfallPageSize
        } label: {
            Text("载入更早的 \(Self.waterfallPageSize) 天")
                .font(.caption)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .id(waterfallLoadMoreID)
    }

    private func waterfallEntryRow(_ entry: TimeEntry) -> some View {
        let isExpanded = expandedEntryID == entry.id
        return VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
                    .frame(width: 8, height: 8)
                    .padding(.top, 4)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.category?.name ?? "未分类")
                            .font(.caption.bold())
                        Text("\(hhmm(entry.startTs))–\(entry.endTs.map(hhmm) ?? "现在")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if editingEntryID == entry.id {
                        VStack(alignment: .trailing, spacing: 6) {
                            NotesEditor(
                                text: $waterfallDraftNotes,
                                isEditing: Binding(
                                    get: { waterfallNotesFocused },
                                    set: { waterfallNotesFocused = $0 }
                                ),
                                placeholder: "备注…",
                                textStyle: .caption1,
                                maximumHeight: 130,
                                onSubmit: { finishWaterfallNotesEditing() }
                            )
                            .frame(maxWidth: .infinity, minHeight: 68, maxHeight: 130, alignment: .topLeading)
                            .padding(7)
                            .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 7))

                            Button("保存") { finishWaterfallNotesEditing() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    } else {
                        Text(entry.notes)
                            .font(.caption)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
            .gesture(
                TapGesture(count: 2)
                    .exclusively(before: TapGesture(count: 1))
                    .onEnded { tap in
                        switch tap {
                        case .first:
                            startEditingWaterfallNotes(entry)
                        case .second:
                            guard editingEntryID == nil else { return }
                            expandedEntryID = isExpanded ? nil : entry.id
                        }
                    }
            )

            if isExpanded {
                EntryEditorCard(entry: entry) {
                    expandedEntryID = nil
                }
            }
        }
        .padding(8)
        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
    }

    private func startEditingWaterfallNotes(_ entry: TimeEntry) {
        expandedEntryID = nil
        editingEntryID = entry.id
        waterfallDraftNotes = entry.notes
        Task { @MainActor in waterfallNotesFocused = true }
    }

    private func commitWaterfallNotes() {
        guard let editingEntryID,
              let entry = allEntries.first(where: { $0.id == editingEntryID })
        else { return }
        if waterfallDraftNotes != entry.notes {
            entry.notes = waterfallDraftNotes
            try? context.save()
        }
        self.editingEntryID = nil
    }

    private func finishWaterfallNotesEditing() {
        commitWaterfallNotes()
        waterfallNotesFocused = false
    }
}
