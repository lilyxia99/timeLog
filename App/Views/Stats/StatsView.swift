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
    case plannedDay
    case targetDay
    case monthAverage

    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: return "当天时间分布"
        case .plannedDay: return "当天计划时间分布"
        case .targetDay: return "目标时间分配"
        case .monthAverage: return "当月平均时间分布"
        }
    }

    var tabTitle: String {
        switch self {
        case .day: return "当天实际"
        case .plannedDay: return "当天计划"
        case .targetDay: return "目标分配"
        case .monthAverage: return "当月平均"
        }
    }
}

/// Each distribution tab remembers its own presentation. Clock distribution
/// keeps a segment at its real time of day; the other two arrange by duration.
private enum DistributionPresentation: String, CaseIterable, Identifiable {
    case descending, ascending, clock

    var id: String { rawValue }
    var title: String {
        switch self {
        case .descending: return "降序"
        case .ascending: return "升序"
        case .clock: return "实际分布"
        }
    }
}

private enum TargetAllocationSelection: Equatable {
    case category(UUID)
    case remaining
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
    @Query private var allPlans: [PlanEntry]
    @Query private var allSubscribedTodos: [SubscribedTodo]
    @Query private var allSubscriptions: [CalendarSubscription]
    @Query private var allScheduleSegments: [PlanScheduleSegment]
    @Query private var allIrregularOccurrences: [IrregularOccurrence]
    @Query private var allSkippedOccurrences: [PlanSkippedOccurrence]
    @Query private var targetAllocations: [TargetTimeAllocation]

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
    @AppStorage("statsDayDistributionPresentation") private var dayPresentationRaw = DistributionPresentation.descending.rawValue
    @AppStorage("statsPlannedDistributionPresentation") private var plannedPresentationRaw = DistributionPresentation.descending.rawValue
    @AppStorage("statsTargetDistributionPresentation") private var targetPresentationRaw = DistributionPresentation.clock.rawValue
    @AppStorage("statsMonthDistributionPresentation") private var monthPresentationRaw = DistributionPresentation.descending.rawValue
    /// Categories whose actual and planned ranges should not count against the
    /// planned-time distribution's available day.
    @AppStorage("statsPlannedExcludedCategories") private var plannedExcludedCSV: String = ""
    @AppStorage("targetTimeAllocationGranularity") private var targetGranularity: Int = 15
    @State private var isTargetGranularityPickerVisible = false
    @State private var targetSelection: TargetAllocationSelection?
    @State private var pendingTargetRanges: [TargetTimeDonut.SelectionRange]?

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

    private var plannedExcludedCategoryIDs: Set<UUID> {
        Set(plannedExcludedCSV.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    private var plannedExcludedCategories: [Category] {
        categories.filter { plannedExcludedCategoryIDs.contains($0.id) }
    }

    private func togglePlannedExclusion(_ id: UUID) {
        var ids = plannedExcludedCategoryIDs
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        plannedExcludedCSV = ids.map(\.uuidString).joined(separator: ",")
    }

    private var distributionPresentation: DistributionPresentation {
        get {
            let raw: String
            switch distributionScope {
            case .day: raw = dayPresentationRaw
            case .plannedDay: raw = plannedPresentationRaw
            case .targetDay: raw = targetPresentationRaw
            case .monthAverage: raw = monthPresentationRaw
            }
            return DistributionPresentation(rawValue: raw) ?? .descending
        }
        nonmutating set {
            switch distributionScope {
            case .day: dayPresentationRaw = newValue.rawValue
            case .plannedDay: plannedPresentationRaw = newValue.rawValue
            case .targetDay: targetPresentationRaw = newValue.rawValue
            case .monthAverage: monthPresentationRaw = newValue.rawValue
            }
        }
    }

    private var distributionPresentationBinding: Binding<DistributionPresentation> {
        Binding(get: { distributionPresentation }, set: { distributionPresentation = $0 })
    }

    private var distributionPresentationPicker: some View {
        Picker("显示方式", selection: distributionPresentationBinding) {
            ForEach(DistributionPresentation.allCases) { presentation in
                Text(presentation.title).tag(presentation)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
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
                        Button("当天计划时间分布") { mode = .pie; distributionScope = .plannedDay }
                        Button("目标时间分配") { mode = .pie; distributionScope = .targetDay }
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

    /// Category rows ordered by the presentation selected for the active tab.
    private func sortedCategories(using totals: [UUID: Double]) -> [Category] {
        categories.sorted { lhs, rhs in
            let l = totals[lhs.id] ?? 0
            let r = totals[rhs.id] ?? 0
            if l == r { return lhs.sortOrder < rhs.sortOrder }
            return distributionPresentation == .ascending ? l < r : l > r
        }
    }

    private var actualClockDistribution: TargetDistribution {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: selectedDay)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart.addingTimeInterval(86_400)
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        var owners = [UUID?](repeating: nil, count: 24 * 60)

        // Later-starting blocks appear on top in the timeline, so use that
        // same ownership rule for an overlapping real-time clock distribution.
        for entry in allEntries.sorted(by: { $0.startTs < $1.startTs }) {
            let start = max(entry.startTs, dayStart)
            let end = min(entry.endTs ?? .now, dayEnd)
            guard end > start else { continue }
            let startMin = max(0, Int(start.timeIntervalSince(dayStart) / 60))
            let endMin = min(24 * 60, Int(ceil(end.timeIntervalSince(dayStart) / 60)))
            for minute in startMin..<max(startMin, endMin) { owners[minute] = entry.category?.id }
        }
        return clockDistribution(owners: owners, categoryByID: categoryByID, prefix: "actual", remainingName: "剩余时间")
    }

    private func clockDistribution(
        owners: [UUID?],
        categoryByID: [UUID: Category],
        prefix: String,
        remainingName: String
    ) -> TargetDistribution {
        func item(for owner: UUID?) -> (id: String, name: String, color: Color) {
            guard let owner, let category = categoryByID[owner] else {
                return ("\(prefix)-remaining", remainingName, Color(hex: Self.remainingColorHex))
            }
            return ("\(prefix)-category:\(owner.uuidString)", category.name, Color(hex: category.colorHex))
        }
        var segments: [TargetTimeDonut.Segment] = []
        var start = 0
        var owner = owners.first ?? nil
        for minute in 1...owners.count {
            let next = minute < owners.count ? owners[minute] : nil
            if next != owner || minute == owners.count {
                let value = item(for: owner)
                segments.append(.init(id: "\(value.id)-\(start)-\(minute)", bucketID: value.id, startMin: start, endMin: minute, color: value.color, name: value.name))
                start = minute
                owner = next
            }
        }
        var totals: [String: Double] = [:]
        var metadata: [String: (String, Color)] = [:]
        for segment in segments {
            totals[segment.bucketID, default: 0] += Double(segment.endMin - segment.startMin) * 60_000
            metadata[segment.bucketID] = (segment.name, segment.color)
        }
        let buckets = totals.compactMap { id, value -> TargetTimeDonut.Bucket? in
            guard let data = metadata[id] else { return nil }
            return .init(id: id, name: data.0, color: data.1, milliseconds: value)
        }.sorted { $0.milliseconds > $1.milliseconds }
        return .init(segments: segments, buckets: buckets)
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

    private struct PlannedTimeInput {
        let blocks: [PlannedTimeStats.Block]
        let exclusions: [PlannedTimeStats.Exclusion]
    }

    /// Builds the day's plan distribution with one owner per minute. Direct
    /// TimeLog plans win over subscriptions; Notion wins over other calendars.
    private var plannedTimeInput: PlannedTimeInput {
        var blocks: [PlannedTimeStats.Block] = []
        var exclusions = actualPlannedExclusions
        let excludedCategoryIDs = plannedExcludedCategoryIDs
        let plans = PlanDayList.sortedPlans(
            on: selectedDay,
            plans: allPlans,
            skipped: allSkippedOccurrences,
            irregular: allIrregularOccurrences
        )
        for plan in plans {
            let times = IrregularPlanService.times(
                for: plan, on: selectedDay, occurrences: allIrregularOccurrences
            ) ?? PlanSchedule.times(
                for: plan, on: selectedDay, segments: allScheduleSegments
            )
            let category = plan.category
            if category.map({ excludedCategoryIDs.contains($0.id) }) == true {
                exclusions.append(.init(startMin: times.startMin, endMin: times.endMin))
                continue
            }
            blocks.append(.init(
                id: "plan:\(plan.id.uuidString)",
                startMin: times.startMin,
                endMin: times.endMin,
                bucketID: category.map { "category:\($0.id.uuidString)" } ?? "direct-plan:uncategorized",
                bucketName: category?.name ?? "未分类计划",
                colorHex: category?.colorHex ?? Self.remainingColorHex,
                priority: .directPlan
            ))
        }

        let subscriptionsByID = Dictionary(
            uniqueKeysWithValues: allSubscriptions.map { ($0.id, $0) }
        )
        let calendar = Calendar.current
        let target = calendar.startOfDay(for: selectedDay)
        for todo in allSubscribedTodos where todo.showsInPlan && !todo.isAllDay {
            let startDay = calendar.startOfDay(for: todo.date)
            let endDay = calendar.startOfDay(for: todo.endDate ?? todo.date)
            guard target >= startDay && target <= endDay else { continue }

            let times: (start: Int, end: Int)
            if startDay == endDay {
                times = (todo.startMin, max(todo.startMin + 1, todo.endMin))
            } else if target == startDay {
                times = (todo.startMin, 24 * 60)
            } else if target == endDay {
                times = (0, max(1, todo.endMin))
            } else {
                times = (0, 24 * 60)
            }

            let subscription = subscriptionsByID[todo.subscriptionID]
            let category = todo.category
            if category.map({ excludedCategoryIDs.contains($0.id) }) == true {
                exclusions.append(.init(startMin: times.start, endMin: times.end))
                continue
            }
            blocks.append(.init(
                id: "subscription:\(todo.id.uuidString)",
                startMin: times.start,
                endMin: times.end,
                bucketID: category.map { "category:\($0.id.uuidString)" }
                    ?? "subscription:\(todo.subscriptionID.uuidString)",
                bucketName: category?.name ?? subscription?.title ?? "订阅日历",
                colorHex: category?.colorHex ?? subscription?.colorHex ?? "#5B7FBF",
                priority: subscription?.source == NotionCalendarService.source ? .notion : .subscription
            ))
        }
        return PlannedTimeInput(blocks: blocks, exclusions: exclusions)
    }

    private var plannedTimeResult: PlannedTimeStats.Result {
        PlannedTimeStats.calculate(
            blocks: plannedTimeInput.blocks,
            excluding: plannedTimeInput.exclusions
        )
    }

    /// The clock view preserves each resolved plan interval at its real time
    /// of day. A category can therefore have several separate arcs while its
    /// legend row still combines those intervals into one total.
    private var plannedClockDistribution: TargetDistribution {
        let resolution = PlannedTimeStats.resolve(
            blocks: plannedTimeInput.blocks,
            excluding: plannedTimeInput.exclusions
        )
        var segments: [TargetTimeDonut.Segment] = []
        var start = 0
        var owner = resolution.owners[0]
        var excluded = resolution.excludedMinutes[0]

        func appendSegment(start: Int, end: Int, owner: PlannedTimeStats.Block?, excluded: Bool) {
            guard end > start else { return }
            if excluded {
                // Excluded actual/planned ranges are intentionally blank:
                // they were removed from the planned-time denominator.
                segments.append(.init(
                    id: "planned-excluded-\(start)-\(end)",
                    bucketID: "planned-excluded",
                    startMin: start,
                    endMin: end,
                    color: .clear,
                    name: ""
                ))
            } else if let owner {
                segments.append(.init(
                    id: "\(owner.id)-\(start)-\(end)",
                    bucketID: owner.bucketID,
                    startMin: start,
                    endMin: end,
                    color: Color(hex: owner.colorHex),
                    name: owner.bucketName
                ))
            } else {
                segments.append(.init(
                    id: "planned-remaining-\(start)-\(end)",
                    bucketID: "planned-remaining",
                    startMin: start,
                    endMin: end,
                    color: Color(hex: Self.remainingColorHex),
                    name: "剩余时间"
                ))
            }
        }

        for minute in 1...resolution.owners.count {
            let nextOwner = minute < resolution.owners.count ? resolution.owners[minute] : nil
            let nextExcluded = minute < resolution.excludedMinutes.count
                ? resolution.excludedMinutes[minute]
                : false
            if nextOwner != owner || nextExcluded != excluded || minute == resolution.owners.count {
                appendSegment(start: start, end: minute, owner: owner, excluded: excluded)
                start = minute
                owner = nextOwner
                excluded = nextExcluded
            }
        }

        var totals: [String: Double] = [:]
        var metadata: [String: (name: String, color: Color)] = [:]
        for segment in segments where segment.bucketID != "planned-excluded" {
            totals[segment.bucketID, default: 0] += Double(segment.endMin - segment.startMin) * 60_000
            metadata[segment.bucketID] = (segment.name, segment.color)
        }
        let buckets = totals.compactMap { id, milliseconds -> TargetTimeDonut.Bucket? in
            guard let item = metadata[id] else { return nil }
            return .init(id: id, name: item.name, color: item.color, milliseconds: milliseconds)
        }
        .sorted { lhs, rhs in
            if lhs.id == "planned-remaining" { return false }
            if rhs.id == "planned-remaining" { return true }
            if lhs.milliseconds != rhs.milliseconds { return lhs.milliseconds > rhs.milliseconds }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return TargetDistribution(segments: segments, buckets: buckets)
    }

    private func plannedBucketCategoryID(_ bucket: PlannedTimeStats.Bucket) -> UUID? {
        guard bucket.id.hasPrefix("category:") else { return nil }
        return UUID(uuidString: String(bucket.id.dropFirst("category:".count)))
    }

    /// Selected actual categories are converted into minute ranges for the
    /// selected day. `PlannedTimeStats` unions these with matching plan ranges.
    private var actualPlannedExclusions: [PlannedTimeStats.Exclusion] {
        let categoryIDs = plannedExcludedCategoryIDs
        guard !categoryIDs.isEmpty else { return [] }

        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: selectedDay)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let now = Date.now

        return allEntries.compactMap { entry -> PlannedTimeStats.Exclusion? in
            guard let categoryID = entry.category?.id, categoryIDs.contains(categoryID) else { return nil }
            let start = max(entry.startTs, dayStart)
            let end = min(entry.endTs ?? now, dayEnd)
            guard end > start else { return nil }

            let startMin = max(0, Int((start.timeIntervalSince(dayStart) / 60.0).rounded(.down)))
            let endMin = min(24 * 60, Int((end.timeIntervalSince(dayStart) / 60.0).rounded(.up)))
            guard endMin > startMin else { return nil }
            return .init(startMin: startMin, endMin: endMin)
        }
    }

    private struct TargetDistribution {
        let segments: [TargetTimeDonut.Segment]
        let buckets: [TargetTimeDonut.Bucket]
    }

    /// Resolves the reusable target allocations into 24-hour clock arcs. The
    /// allocation service keeps them non-overlapping; the later row wins here
    /// too, so a partially migrated store still behaves predictably.
    private var targetDistribution: TargetDistribution {
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        var owners = [UUID?](repeating: nil, count: 24 * 60)
        for allocation in targetAllocations.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
            guard categoryByID[allocation.categoryID] != nil else { continue }
            let start = max(0, min(24 * 60, allocation.startMin))
            let end = max(start, min(24 * 60, allocation.endMin))
            for minute in start..<end { owners[minute] = allocation.categoryID }
        }

        func item(for owner: UUID?) -> (id: String, name: String, color: Color) {
            guard let owner, let category = categoryByID[owner] else {
                return ("target-remaining", "剩余时间", Color(hex: Self.remainingColorHex))
            }
            return ("target-category:\(owner.uuidString)", category.name, Color(hex: category.colorHex))
        }

        var segments: [TargetTimeDonut.Segment] = []
        var start = 0
        var owner = owners[0]
        for minute in 1...24 * 60 {
            let next = minute < 24 * 60 ? owners[minute] : nil
            if next != owner || minute == 24 * 60 {
                let item = item(for: owner)
                segments.append(.init(
                    id: "\(item.id)-\(start)-\(minute)",
                    bucketID: item.id,
                    startMin: start,
                    endMin: minute,
                    color: item.color,
                    name: item.name
                ))
                start = minute
                owner = next
            }
        }

        var totals: [String: Double] = [:]
        var metadata: [String: (name: String, color: Color)] = [:]
        for segment in segments {
            totals[segment.bucketID, default: 0] += Double(segment.endMin - segment.startMin) * 60_000
            metadata[segment.bucketID] = (segment.name, segment.color)
        }
        let buckets = totals.compactMap { id, milliseconds -> TargetTimeDonut.Bucket? in
            guard let item = metadata[id] else { return nil }
            return .init(id: id, name: item.name, color: item.color, milliseconds: milliseconds)
        }
        .sorted { lhs, rhs in
            if lhs.id == "target-remaining" { return false }
            if rhs.id == "target-remaining" { return true }
            if lhs.milliseconds != rhs.milliseconds { return lhs.milliseconds > rhs.milliseconds }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return TargetDistribution(segments: segments, buckets: buckets)
    }

    private func assignTargetRanges(_ ranges: [TargetTimeDonut.SelectionRange], to selection: TargetAllocationSelection) {
        let categoryID: UUID?
        switch selection {
        case .category(let id): categoryID = id
        case .remaining: categoryID = nil
        }
        var allocations = targetAllocations
        for range in ranges {
            TargetTimeAllocationService.assign(
                categoryID: categoryID,
                startMin: range.startMin,
                endMin: range.endMin,
                allocations: allocations,
                in: context
            )
            allocations = (try? context.fetch(FetchDescriptor<TargetTimeAllocation>())) ?? allocations
        }
    }

    private func selectTargetOwner(_ selection: TargetAllocationSelection) {
        // A selected owner is an editing mode, not a mandatory state. Tapping
        // it again returns the chart to browse-only mode, which prevents a
        // later drag from overwriting a range by accident.
        if targetSelection == selection {
            targetSelection = nil
            return
        }
        targetSelection = selection
        if let pendingTargetRanges {
            assignTargetRanges(pendingTargetRanges, to: selection)
            self.pendingTargetRanges = nil
        }
    }

    private func handleTargetRanges(_ ranges: [TargetTimeDonut.SelectionRange]) {
        if let targetSelection {
            assignTargetRanges(ranges, to: targetSelection)
        } else {
            pendingTargetRanges = ranges
        }
    }

    @ViewBuilder
    private var pieBody: some View {
        if distributionScope == .plannedDay {
            plannedPieBody
        } else if distributionScope == .targetDay {
            targetPieBody
        } else {
            actualPieBody
        }
    }

    private var actualPieBody: some View {
        let monthAverage = distributionScope == .monthAverage
            ? (cachedMonthAverage ?? MonthAverageStatsResult(totals: [:], recordedDayCount: 0))
            : MonthAverageStatsResult(totals: [:], recordedDayCount: 0)
        let displayTotals = distributionScope == .day
            ? DayStats.totals(for: selectedDay, entries: allEntries)
            : monthAverage.totals
        let remainingMs = max(0, 86_400_000 - displayTotals.values.reduce(0, +))
        let displayCategories = categories.sorted { lhs, rhs in
            let left = displayTotals[lhs.id] ?? 0
            let right = displayTotals[rhs.id] ?? 0
            if left != right {
                return distributionPresentation == .ascending ? left < right : left > right
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        let displaySlices = slices(
            categories: displayCategories,
            totals: displayTotals,
            remainingMs: remainingMs
        )

        return ScrollView {
            VStack(spacing: 12) {
                Picker("统计分支", selection: $distributionScope) {
                    ForEach(StatsDistributionScope.allCases) { scope in
                        Text(scope.tabTitle).tag(scope)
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

                distributionPresentationPicker.padding(.horizontal)

                if distributionPresentation == .clock, distributionScope == .day {
                    TargetTimeDonut(
                        segments: actualClockDistribution.segments,
                        buckets: actualClockDistribution.buckets,
                        granularity: 15,
                        isInteractive: false,
                        centerTitle: "当天实际",
                        onRangesSelected: { _ in }
                    )
                    .frame(height: 270)
                    .padding(.horizontal, 4)
                } else {
                    DonutChart(slices: displaySlices.map {
                        DonutChart.Slice(id: $0.id, color: $0.color, value: $0.value, name: $0.name)
                    })
                    .frame(height: 260)
                    .padding(.horizontal, 4)
                }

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

    private var targetPieBody: some View {
        let distribution = targetDistribution
        let totals = Dictionary(uniqueKeysWithValues: distribution.buckets.map { ($0.id, $0.milliseconds) })
        let orderedBuckets = distribution.buckets.sorted { lhs, rhs in
            if distributionPresentation == .ascending { return lhs.milliseconds < rhs.milliseconds }
            return lhs.milliseconds > rhs.milliseconds
        }

        return ScrollView {
            VStack(spacing: 12) {
                Picker("统计分支", selection: $distributionScope) {
                    ForEach(StatsDistributionScope.allCases) { scope in
                        Text(scope.tabTitle).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                distributionPresentationPicker.padding(.horizontal)

                HStack(spacing: 8) {
                    Button {
                        isTargetGranularityPickerVisible.toggle()
                    } label: {
                        Label("精细度 \(targetGranularity) 分钟", systemImage: "slider.horizontal.3")
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(.systemGray5))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Text(targetSelection == nil ? "先拖拽或先选分类" : "拖拽会直接覆盖原有分配")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal)

                if isTargetGranularityPickerVisible {
                    HStack(spacing: 8) {
                        ForEach([5, 10, 15, 30, 60], id: \.self) { value in
                            Button("\(value)分") {
                                targetGranularity = value
                                isTargetGranularityPickerVisible = false
                            }
                            .font(.caption)
                            .buttonStyle(.borderedProminent)
                            .tint(targetGranularity == value ? .accentColor : .gray)
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if distributionPresentation == .clock {
                    TargetTimeDonut(
                        segments: distribution.segments,
                        buckets: distribution.buckets,
                        granularity: targetGranularity,
                        isInteractive: true,
                        centerTitle: "目标时间",
                        persistentSelectionRanges: pendingTargetRanges ?? [],
                        onRangesSelected: handleTargetRanges
                    )
                    .frame(height: 270)
                    .padding(.horizontal, 4)
                } else {
                    DonutChart(slices: orderedBuckets.map {
                        DonutChart.Slice(id: $0.id, color: $0.color, value: $0.milliseconds, name: $0.name)
                    })
                    .frame(height: 260)
                    .padding(.horizontal, 4)
                }

                if pendingTargetRanges != nil {
                    Text("已选范围，点击下方分类来分配；点“剩余时间”可清除这个范围。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                }

                VStack(spacing: 0) {
                    ForEach(categories.sorted { lhs, rhs in
                        let left = totals["target-category:\(lhs.id.uuidString)"] ?? 0
                        let right = totals["target-category:\(rhs.id.uuidString)"] ?? 0
                        return distributionPresentation == .ascending ? left < right : left > right
                    }) { category in
                        targetLegendRow(
                            categoryID: category.id,
                            color: Color(hex: category.colorHex),
                            name: category.name,
                            milliseconds: totals["target-category:\(category.id.uuidString)"] ?? 0
                        )
                    }
                    targetRemainingLegendRow(milliseconds: totals["target-remaining"] ?? 0)
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 16)
        }
    }

    private func targetLegendRow(
        categoryID: UUID,
        color: Color,
        name: String,
        milliseconds: Double
    ) -> some View {
        let isSelected = targetSelection == .category(categoryID)
        return Button {
            selectTargetOwner(.category(categoryID))
        } label: {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(name).font(.subheadline)
                Spacer()
                Text(TimeFormatting.fmtDur(milliseconds))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Text(String(format: "%.1f%%", milliseconds / 86_400_000 * 100))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 9)
            .background(color.opacity(isSelected ? 0.26 : 0.12), in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .trailing) {
                if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(color).padding(.trailing, 4) }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    private func targetRemainingLegendRow(milliseconds: Double) -> some View {
        let isSelected = targetSelection == .remaining
        let color = Color(hex: Self.remainingColorHex)
        return Button {
            selectTargetOwner(.remaining)
        } label: {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text("剩余时间").font(.subheadline)
                Spacer()
                Text(TimeFormatting.fmtDur(milliseconds))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                Text(String(format: "%.1f%%", milliseconds / 86_400_000 * 100))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 9)
            .background(color.opacity(isSelected ? 0.26 : 0.12), in: RoundedRectangle(cornerRadius: 8))
            .overlay(alignment: .trailing) {
                if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(color).padding(.trailing, 4) }
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    private var plannedPieBody: some View {
        let result = plannedTimeResult
        let clockDistribution = plannedClockDistribution
        let availableMs = result.availableMilliseconds
        let remainingMs = max(0, availableMs - result.totalMilliseconds)
        let buckets: [PlannedTimeStats.Bucket] = distributionPresentation == .ascending
            ? Array(result.buckets.reversed())
            : result.buckets
        let visibleBuckets = buckets.filter { bucket in
            guard let categoryID = plannedBucketCategoryID(bucket) else { return true }
            return !hiddenIDs.contains(categoryID)
        }

        return ScrollView {
            VStack(spacing: 12) {
                Picker("统计分支", selection: $distributionScope) {
                    ForEach(StatsDistributionScope.allCases) { scope in
                        Text(scope.tabTitle).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                HStack {
                    Text("同一时间只统计优先级最高的计划")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal)

                distributionPresentationPicker.padding(.horizontal)

                HStack(spacing: 8) {
                    Menu {
                        if !plannedExcludedCategoryIDs.isEmpty {
                            Button(role: .destructive) {
                                plannedExcludedCSV = ""
                            } label: {
                                Label("不过滤任何分类", systemImage: "xmark.circle")
                            }
                            Divider()
                        }

                        ForEach(categories) { category in
                            let isExcluded = plannedExcludedCategoryIDs.contains(category.id)
                            Button {
                                togglePlannedExclusion(category.id)
                            } label: {
                                Label(
                                    category.name,
                                    systemImage: isExcluded ? "checkmark.circle.fill" : "circle"
                                )
                            }
                        }
                    } label: {
                        Label(
                            plannedExcludedCategories.isEmpty
                                ? "排除分类"
                                : "排除 \(plannedExcludedCategories.count) 个分类",
                            systemImage: "line.3.horizontal.decrease.circle"
                        )
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color(.systemGray5))
                        .clipShape(Capsule())
                    }

                    if !plannedExcludedCategories.isEmpty {
                        Text("已排除实际与计划中的：\(plannedExcludedCategories.map(\.name).joined(separator: "、"))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal)

                if distributionPresentation == .clock {
                    TargetTimeDonut(
                        segments: clockDistribution.segments,
                        buckets: clockDistribution.buckets,
                        granularity: 15,
                        isInteractive: false,
                        centerTitle: "当天计划",
                        onRangesSelected: { _ in }
                    )
                    .frame(height: 270)
                    .padding(.horizontal, 4)
                } else {
                    // The chart must consume the same order as its legend;
                    // using result.buckets here made the list flip while the
                    // pie stayed visually unchanged.
                    DonutChart(slices: visibleBuckets.map {
                            DonutChart.Slice(
                                id: $0.id,
                                color: Color(hex: $0.colorHex),
                                value: $0.milliseconds,
                                name: $0.name
                            )
                        } + (hideRemaining ? [] : [
                            DonutChart.Slice(
                                id: "planned-remaining",
                                color: Color(hex: Self.remainingColorHex),
                                value: remainingMs,
                                name: "剩余时间"
                            )
                        ]))
                    .frame(height: 260)
                    .padding(.horizontal, 4)
                }

                VStack(spacing: 0) {
                    ForEach(Array(buckets)) { bucket in
                        let categoryID = plannedBucketCategoryID(bucket)
                        legendRow(
                            id: categoryID,
                            color: Color(hex: bucket.colorHex),
                            name: bucket.name,
                            ms: bucket.milliseconds,
                            hidden: categoryID.map(hiddenIDs.contains) ?? false,
                            togglable: categoryID != nil,
                            denominatorMs: availableMs
                        )
                    }

                    legendRow(
                        id: nil,
                        color: Color(hex: Self.remainingColorHex),
                        name: "剩余时间",
                        ms: remainingMs,
                        hidden: hideRemaining,
                        togglable: true,
                        denominatorMs: availableMs
                    )
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 16)
        }
    }

    private func legendRow(
        id: UUID?,
        color: Color,
        name: String,
        ms: Double,
        hidden: Bool,
        togglable: Bool,
        denominatorMs: Double = 86_400_000
    ) -> some View {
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
                Text(String(format: "%.1f%%", denominatorMs > 0 ? ms / denominatorMs * 100 : 0))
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
            AppGroup.markDataChanged()
            WidgetRefresher.reloadWaterfallWidget()
        }
        self.editingEntryID = nil
    }

    private func finishWaterfallNotesEditing() {
        commitWaterfallNotes()
        waterfallNotesFocused = false
    }
}
