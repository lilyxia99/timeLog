import SwiftUI
import SwiftData

private enum GoalCardDisplayMode: CaseIterable {
    case heatmap, progress, trend

    var accessibilityLabel: String {
        switch self {
        case .heatmap: return "热力图"
        case .progress: return "目标进度"
        case .trend: return "趋势"
        }
    }
}

private struct GoalProgress {
    let current: Int
    let target: Int
    let unit: String
    let title: String
    let isMaximum: Bool

    var fraction: Double {
        guard target > 0 else { return 0 }
        return min(1, Double(current) / Double(target))
    }

    var ratioText: String { "\(current) / \(target) \(unit)" }
    var summary: String { "\(title) \(ratioText)" }
    var isWarning: Bool { isMaximum && Double(current) / Double(max(1, target)) >= 0.8 }
}

struct HabitGoalsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \HabitGoal.createdAt) private var goals: [HabitGoal]
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var entries: [TimeEntry]
    @Query private var plans: [PlanEntry]
    @Query private var completions: [PlanCompletion]
    @Query private var medals: [Medal]
    let selectedDay: Date

    @State private var editingGoal: HabitGoal?
    @State private var showingNewGoal = false

    private func refreshMedalStamps() {
        // Scoring a medal reads a long history, so this must never run inline
        // during a tab switch: nothing on screen needs it to have finished, and
        // doing it on appear made opening 统计 stutter.
        guard !medals.isEmpty else { return }
        Task { @MainActor in
            // Let the destination render before scanning long goal histories.
            // Without this, switching into the goals/medals surface looked
            // like the navigation tap had been ignored.
            await Task.yield()
            let changed = MedalService.refreshEarnedStamps(
                medals: medals, goals: goals,
                entries: entries, plans: plans, completions: completions
            )
            guard changed else { return }
            WidgetRefresher.saveAndSyncGoalWidgets(context)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("把已记录的时间变成可见的习惯。每个方格代表一天；点亮表示当天达成。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button { showingNewGoal = true } label: { Label("新目标", systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }

                if goals.isEmpty {
                    ContentUnavailableView("还没有目标", systemImage: "target", description: Text("创建一个分类时长目标或连续打卡习惯。"))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 48)
                } else {
                    ForEach(goals) { goal in
                        GoalCard(goal: goal, medals: medals, categories: categories, entries: entries, plans: plans, completions: completions, anchor: selectedDay)
                            .contentShape(Rectangle())
                            .onTapGesture { editingGoal = goal }
                    }
                }
            }
            .padding()
        }
        // Stamps newly earned medals so the widget can order by "most
        // recently earned" and the card can say when it landed.
        .onAppear(perform: refreshMedalStamps)
        .onChange(of: entries.count) { refreshMedalStamps() }
        .onChange(of: completions.count) { refreshMedalStamps() }
        .sheet(isPresented: $showingNewGoal) {
            GoalEditorSheet(categories: categories, plans: plans) { goal in
                context.insert(goal)
                WidgetRefresher.saveAndSyncGoalWidgets(context)
            }
        }
        .sheet(item: $editingGoal) { goal in
            GoalEditorSheet(categories: categories, plans: plans, goal: goal) { _ in
                WidgetRefresher.saveAndSyncGoalWidgets(context)
            } onDelete: {
                context.delete(goal)
                WidgetRefresher.saveAndSyncGoalWidgets(context)
            }
        }
    }
}

private struct GoalCard: View {
    let goal: HabitGoal
    let medals: [Medal]
    let categories: [Category]
    let entries: [TimeEntry]
    let plans: [PlanEntry]
    let completions: [PlanCompletion]
    let anchor: Date
    @State private var displayedMonth: Date
    @State private var displayMode: GoalCardDisplayMode = .heatmap

    init(goal: HabitGoal, medals: [Medal], categories: [Category], entries: [TimeEntry], plans: [PlanEntry], completions: [PlanCompletion], anchor: Date) {
        self.goal = goal
        self.medals = medals
        self.categories = categories
        self.entries = entries
        self.plans = plans
        self.completions = completions
        self.anchor = anchor
        _displayedMonth = State(initialValue: Calendar.current.dateInterval(of: .month, for: anchor)?.start ?? anchor)
    }

    private var goalMedals: [Medal] { MedalService.medals(for: goal, in: medals) }
    private var category: Category? { categories.first { $0.id == goal.categoryID } }
    private var color: Color { Color(hex: goal.customColorHex ?? category?.colorHex ?? "#8B8F97") }
    private var calendar: Calendar { .current }
    private var monthDays: [Date?] {
        guard let interval = calendar.dateInterval(of: .month, for: displayedMonth),
              let count = calendar.range(of: .day, in: .month, for: displayedMonth)?.count
        else { return [] }
        let leading = (calendar.component(.weekday, from: interval.start) + 5) % 7
        return Array(repeating: nil, count: leading) + (1...count).compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: interval.start) }
    }

    private var goalProgress: GoalProgress {
        switch goal.kind {
        case .weeklyTotal:
            let current = HabitGoalService.weeklyMinutes(for: goal, weekContaining: anchor, entries: entries)
            return GoalProgress(current: current, target: goal.targetMinutes, unit: "分", title: "本周", isMaximum: false)
        case .monthlyTotal:
            let current = HabitGoalService.monthlyMinutes(for: goal, monthContaining: displayedMonth, entries: entries)
            return GoalProgress(current: current, target: goal.targetMinutes, unit: "分", title: "本月", isMaximum: false)
        case .monthlyCompletionCount:
            let reference = calendar.isDate(displayedMonth, equalTo: .now, toGranularity: .month) ? Date.now : displayedMonth
            let current = HabitGoalService.completionCount(for: goal, containing: reference, plans: plans, completions: completions)
            return GoalProgress(current: current, target: goal.targetMinutes, unit: "次", title: "\(completionPeriodTitle)完成", isMaximum: false)
        case .dailyMinimum:
            return GoalProgress(current: HabitGoalService.minutes(for: goal, on: .now, entries: entries), target: goal.targetMinutes, unit: "分", title: "今日", isMaximum: false)
        case .dailyMaximum:
            return GoalProgress(current: HabitGoalService.minutes(for: goal, on: .now, entries: entries), target: goal.targetMinutes, unit: "分", title: "今日上限", isMaximum: true)
        case .weeklyDayMinimum:
            return GoalProgress(current: HabitGoalService.minutes(for: goal, on: .now, entries: entries), target: goal.targetMinutes, unit: "分", title: "今日", isMaximum: false)
        }
    }

    private var progressText: String { goalProgress.summary }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(goal.title).font(.headline)
                    if !goal.subtitle.isEmpty { Text(goal.subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(category?.name ?? "已删除分类")
                    .font(.caption2.bold()).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 4).background(color, in: Capsule())
            }
            Text(progressText).font(.caption).foregroundStyle(.secondary)
            Text(secondaryText)
                .font(.caption2).foregroundStyle(.secondary)

            if !goalMedals.isEmpty {
                GoalMedalStrip(
                    medals: goalMedals, color: color
                )
            }

            HStack {
                Button { shiftMonth(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("上个月")
                Spacer()
                Text(displayedMonth.formatted(.dateTime.year().month(.wide)))
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Spacer()
                Button { shiftMonth(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("下个月")
            }

            if displayMode == .trend {
                GoalTrendChart(
                    goal: goal, entries: entries, plans: plans,
                    completions: completions, anchor: anchor, color: color
                )
            } else if displayMode == .progress {
                HStack(spacing: 18) {
                    ZStack {
                        Circle().stroke(Color.secondary.opacity(0.16), lineWidth: 9)
                        Circle()
                            .trim(from: 0, to: goalProgress.fraction)
                            .stroke(goalProgress.isWarning ? Color.orange : color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int((goalProgress.fraction * 100).rounded()))%")
                                .font(.caption.bold())
                            Text("进度").font(.system(size: 9)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 66, height: 66)

                    VStack(alignment: .leading, spacing: 7) {
                        Text(goalProgress.ratioText)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(goalProgress.isWarning ? Color.orange : color)
                        ProgressView(value: goalProgress.fraction)
                            .tint(goalProgress.isWarning ? Color.orange : color)
                        if goalProgress.isMaximum {
                            Text(goalProgress.isWarning ? "已接近每日上限" : "请留意不要超过上限")
                                .font(.caption2)
                                .foregroundStyle(goalProgress.isWarning ? Color.orange : Color.secondary)
                        } else {
                            Text(goalProgress.title + "目标进度")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 82)
            } else if goal.kind == .monthlyCompletionCount && goal.completionPeriod != .day {
                CompletionPeriodHeatmap(
                    goal: goal, plans: plans, completions: completions,
                    anchor: displayedMonth, color: color
                )
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                    ForEach(Array(monthDays.enumerated()), id: \.offset) { _, day in
                        if let day {
                            let active = HabitGoalService.isActiveDay(goal, on: day)
                            let isToday = Calendar.current.isDateInToday(day)
                            let isPastOrToday = day <= Date.now
                            let visible = active
                            let met = visible && isPastOrToday && HabitGoalService.isMet(goal, on: day, entries: entries, plans: plans, completions: completions)
                            RoundedRectangle(cornerRadius: 3)
                                .fill(met ? color : Color.secondary.opacity(visible && !isToday ? 0.14 : 0))
                                .overlay {
                                    if isToday && visible {
                                        RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.9), lineWidth: 1.5)
                                        Text("今")
                                            .font(.caption2.bold())
                                            .foregroundStyle(.white)
                                            .shadow(color: .black.opacity(0.45), radius: 1)
                                    }
                                }
                                .aspectRatio(1, contentMode: .fit)
                                .accessibilityLabel("\(day.formatted(date: .abbreviated, time: .omitted))：\(visible ? (met ? "已达成" : "未达成") : "不在有效期")")
                        } else {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                        }
                    }
                }
            }
            HStack(spacing: 7) {
                Spacer()
                ForEach(Array(GoalCardDisplayMode.allCases.enumerated()), id: \.offset) { _, mode in
                    Button { displayMode = mode } label: {
                        Circle()
                            .fill(displayMode == mode ? color : Color.secondary.opacity(0.25))
                            .frame(width: displayMode == mode ? 7 : 5, height: displayMode == mode ? 7 : 5)
                            .frame(width: 40, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.accessibilityLabel)
                }
                Spacer()
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 12)
                    .onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height), abs(value.translation.width) > 60 else { return }
                        // Step one page at a time now that there are three, and
                        // stop at the ends rather than wrapping around.
                        let pages = GoalCardDisplayMode.allCases
                        guard let current = pages.firstIndex(of: displayMode) else { return }
                        let step = value.translation.width < 0 ? 1 : -1
                        let destination = pages[min(pages.count - 1, max(0, current + step))]
                        DispatchQueue.main.async { displayMode = destination }
                    }
            )
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }

    private func format(_ minutes: Int) -> String {
        minutes >= 60 ? String(format: "%d小时%d分", minutes / 60, minutes % 60) : "\(minutes)分"
    }

    private var secondaryText: String {
        if goal.kind == .monthlyCompletionCount { return "每个方格表示当天至少完成了一项该分类待办" }
        return "近 30 日平均：\(format(HabitGoalService.averageDailyMinutes(for: goal, endingAt: min(anchor, Date.now), entries: entries))) / 天"
    }

    private var completionPeriodTitle: String {
        guard goal.completionEveryN == 1 else { return "本周期" }
        switch goal.completionPeriod { case .day: return "今日"; case .week: return "本周"; case .month: return "本月" }
    }

    private func shiftMonth(_ offset: Int) {
        displayedMonth = calendar.date(byAdding: .month, value: offset, to: displayedMonth) ?? displayedMonth
    }
}

private struct CompletionPeriodHeatmap: View {
    let goal: HabitGoal
    let plans: [PlanEntry]
    let completions: [PlanCompletion]
    let anchor: Date
    let color: Color
    private let calendar = Calendar.current

    private var unit: Calendar.Component { goal.completionPeriod == .week ? .weekOfYear : .month }
    private var periods: [Date] {
        guard let year = calendar.dateInterval(of: .year, for: anchor) else { return [] }
        var result: [Date] = []
        var cursor = calendar.dateInterval(of: unit, for: year.start)?.start ?? year.start
        while cursor < year.end {
            result.append(cursor)
            guard let next = calendar.date(byAdding: unit, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(goal.completionPeriod == .week ? "每格一周 · 全年" : "每格一月 · 全年")
                .font(.caption2).foregroundStyle(.secondary)
            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: goal.completionPeriod == .week ? 13 : 6),
                spacing: 3
            ) {
                ForEach(periods, id: \.self) { date in
                    let active = HabitGoalService.isActiveDay(goal, on: date)
                    let isCurrent = calendar.isDate(date, equalTo: .now, toGranularity: unit)
                    let visible = active && date <= Date.now
                    let met = visible && HabitGoalService.completionCount(for: goal, containing: date, plans: plans, completions: completions) >= goal.targetMinutes
                    RoundedRectangle(cornerRadius: 3)
                        .fill(met ? color : Color.secondary.opacity(active && !isCurrent ? 0.14 : 0))
                        .overlay {
                            if isCurrent && active {
                                RoundedRectangle(cornerRadius: 3).stroke(color.opacity(0.9), lineWidth: 1.5)
                                Text("今")
                                    .font(.caption2.bold())
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.45), radius: 1)
                            }
                        }
                        .aspectRatio(goal.completionPeriod == .week ? 1 : 2.2, contentMode: .fit)
                }
            }
        }
    }
}

private struct GoalEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let categories: [Category]
    let plans: [PlanEntry]
    var goal: HabitGoal?
    let onSave: (HabitGoal) -> Void
    var onDelete: (() -> Void)?

    @State private var title = ""
    @State private var subtitle = ""
    @State private var categoryID: UUID?
    /// Categories counted in addition to the primary one.
    @State private var additionalCategoryIDs: Set<UUID> = []
    /// Every todo this goal counts. The first one saved becomes the primary
    /// `completionPlanID`, which keeps older single-todo goals valid.
    @State private var selectedPlanIDs: Set<UUID> = []
    @State private var kind: HabitGoalKind = .dailyMinimum
    @State private var targetMinutes = 30
    @State private var customColorHex: String?
    @State private var weekdayMask = 0b111_1111
    @State private var completionSource: HabitGoalCompletionSource = .category
    /// Which kinds of source this goal counts; any combination is allowed.
    @State private var completionSources: Set<HabitGoalCompletionSource> = [.category]
    @State private var completionPlanID: UUID?
    @State private var completionPeriod: HabitGoalCompletionPeriod = .month
    @State private var completionEveryN = 1
    @State private var hasStartDate = false
    @State private var hasEndDate = false
    @State private var startDate = Date.now
    @State private var endDate = Date.now
    @State private var warningEnabled = false
    @State private var warningTime = Date.now
    @State private var warningLeadMinutes = 10
    @State private var isSaving = false
    @State private var notificationPermissionDenied = false

    var body: some View {
        NavigationStack {
            Form {
                Section("目标") {
                    TextField("名称，例如：每日创作", text: $title)
                    TextField("小组件简介（可留空）", text: $subtitle)
                    // A navigation-link Picker inside this editing sheet can
                    // be popped while SwiftData is updating the category
                    // selection, which crashes on a newly-created goal. A
                    // direct menu has no secondary navigation state to lose.
                    HStack {
                        Text("分类")
                        Spacer()
                        Menu {
                            ForEach(categories) { category in
                                Button {
                                    categoryID = category.id
                                    additionalCategoryIDs.remove(category.id)
                                } label: {
                                    Label(category.name, systemImage: categoryID == category.id ? "checkmark" : "circle")
                                }
                            }
                        } label: {
                            Text(categories.first(where: { $0.id == categoryID })?.name ?? "选择分类")
                                .foregroundStyle(categoryID == nil ? Color.secondary : Color.primary)
                        }
                    }
                    // A habit is often spread over more than one category —
                    // "创作" and "研读学习" can both count towards writing.
                    NavigationLink {
                        ExtraCategoryPicker(
                            categories: categories,
                            primaryID: categoryID,
                            selected: $additionalCategoryIDs
                        )
                    } label: {
                        HStack {
                            Text("同时统计")
                            Spacer()
                            Text(extraCategorySummary)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Picker("规则", selection: $kind) {
                        ForEach(HabitGoalKind.allCases) { Text($0.title).tag($0) }
                    }
                    HStack(spacing: 10) {
                        Text(targetUnitLabel)
                        Spacer()
                        Button { targetMinutes = max(1, targetMinutes - 1) } label: { Image(systemName: "minus") }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("减少目标")
                        TextField("目标", value: $targetMinutes, format: .number)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.center)
                            .frame(width: 54)
                            .textFieldStyle(.roundedBorder)
                        Button { targetMinutes = min(1_440, targetMinutes + 1) } label: { Image(systemName: "plus") }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("增加目标")
                    }
                }
                Section("热力图颜色") {
                    Toggle("跟随分类颜色", isOn: Binding(
                        get: { customColorHex == nil },
                        set: { followsCategory in
                            customColorHex = followsCategory ? nil : (categories.first(where: { $0.id == categoryID })?.colorHex ?? CategoryOrdering.palette.first)
                        }
                    ))
                    if let customColorHex {
                        ColorPickerGrid(selected: customColorHex) { self.customColorHex = $0 }
                    }
                }
                Section("统计来源") {
                    // Not three-way exclusive: a goal can count categories and
                    // both kinds of todo together.
                    ForEach(HabitGoalCompletionSource.allCases) { source in
                        Toggle(source.title, isOn: Binding(
                            get: { completionSources.contains(source) },
                            set: { isOn in
                                if isOn {
                                    completionSources.insert(source)
                                } else {
                                    completionSources.remove(source)
                                }
                            }
                        ))
                    }
                    if countsAnyTodoSource {
                        // Multi-select: one goal often spans several todos —
                        // 备课 and 批改 can both count as "教学".
                        NavigationLink {
                            PlanSourcePicker(
                                plans: completionCandidates,
                                selected: Binding(
                                    get: { selectedPlanIDs },
                                    set: { selectedPlanIDs = $0 }
                                )
                            )
                        } label: {
                            HStack {
                                Text("待办")
                                Spacer()
                                Text(planSourceSummary)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                if let goal {
                    GoalMedalsSection(goal: goal)
                } else {
                    Section("奖章") {
                        Text("保存目标后就可以为它添加奖章。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if kind == .monthlyCompletionCount {
                    Section("完成次数周期") {
                        Picker("周期", selection: $completionPeriod) {
                            ForEach(HabitGoalCompletionPeriod.allCases) { Text($0.title).tag($0) }
                        }
                        Stepper("每 \(completionEveryN) \(completionPeriod.title)", value: $completionEveryN, in: 1...31)
                    }
                }
                Section("有效期（留空即持续）") {
                    Toggle("限定开始日", isOn: $hasStartDate.animation())
                    if hasStartDate { DatePicker("开始", selection: $startDate, displayedComponents: .date) }
                    Toggle("限定结束日", isOn: $hasEndDate.animation())
                    if hasEndDate {
                        DatePicker("结束", selection: $endDate, in: (hasStartDate ? startDate : .distantPast)..., displayedComponents: .date)
                    }
                }
                if kind != .monthlyCompletionCount {
                    Section("目标警告") {
                        Toggle("手机提醒", isOn: $warningEnabled.animation())
                        if warningEnabled {
                            if kind == .dailyMaximum {
                                Stepper(
                                    "离上限还差 \(warningLeadMinutes) 分钟时提醒",
                                    value: $warningLeadMinutes,
                                    in: 1...max(1, targetMinutes)
                                )
                                Text("当前目标累计到 \(max(0, targetMinutes - warningLeadMinutes)) 分钟时提醒。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                DatePicker(
                                    "未达到目标时提醒",
                                    selection: $warningTime,
                                    displayedComponents: .hourAndMinute
                                )
                                Text(minimumWarningExplanation)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if kind == .weeklyDayMinimum {
                    Section("生效日") {
                        HStack {
                            ForEach(0..<7, id: \.self) { index in
                                let selected = weekdayMask & (1 << index) != 0
                                Button(["一","二","三","四","五","六","日"][index]) { weekdayMask ^= (1 << index) }
                                    .buttonStyle(.bordered)
                                    .tint(selected ? .accentColor : .gray)
                            }
                        }
                    }
                }
                if let onDelete {
                    Section { Button("删除目标", role: .destructive) { onDelete(); dismiss() } }
                }
            }
            .navigationTitle(goal == nil ? "一个小目标" : "编辑目标")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "保存中…" : "保存") { save() }
                        .disabled(
                            isSaving || categoryID == nil || completionSources.isEmpty
                                || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                }
            }
            .onAppear {
                guard let goal else {
                    categoryID = categories.first?.id
                    warningTime = warningDate(for: 20 * 60)
                    return
                }
                additionalCategoryIDs = Set(goal.additionalCategoryIDs)
                selectedPlanIDs = Set(goal.countedPlanIDs)
                title = goal.title; subtitle = goal.subtitle; categoryID = goal.categoryID; kind = goal.kind; targetMinutes = goal.targetMinutes; weekdayMask = goal.weekdayMask
                completionSources = Set(goal.completionSources)
                completionSource = goal.completionSource; completionPlanID = goal.completionPlanID; completionPeriod = goal.completionPeriod; completionEveryN = goal.completionEveryN; customColorHex = goal.customColorHex
                if let start = goal.startDate { hasStartDate = true; startDate = start }
                if let end = goal.endDate { hasEndDate = true; endDate = end }
                warningEnabled = goal.warningEnabled
                warningTime = warningDate(for: goal.warningMinuteOfDay)
                warningLeadMinutes = goal.warningLeadMinutes
            }
            .alert("目标已保存", isPresented: $notificationPermissionDenied) {
                Button("知道了") { dismiss() }
            } message: {
                Text("TimeLog 没有通知权限。请在系统设置中允许通知，目标警告才会出现。")
            }
        }
    }

    /// Names of the counted todos, or a placeholder when none are chosen.
    private var planSourceSummary: String {
        let names = completionCandidates
            .filter { selectedPlanIDs.contains($0.id) }
            .map { $0.todo.isEmpty ? ($0.category?.name ?? "未命名待办") : $0.todo }
        if names.isEmpty { return "选择待办" }
        if names.count <= 2 { return names.joined(separator: "、") }
        return "\(names[0])等 \(names.count) 项"
    }

    /// Names of the extra categories, or a placeholder when there are none.
    private var extraCategorySummary: String {
        let names = categories
            .filter { additionalCategoryIDs.contains($0.id) && $0.id != categoryID }
            .map(\.name)
        return names.isEmpty ? "仅主分类" : names.joined(separator: "、")
    }

    private func save() {
        guard let categoryID else { return }
        let result = goal ?? HabitGoal(title: title, categoryID: categoryID, kind: kind, targetMinutes: targetMinutes)
        result.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        result.subtitle = subtitle.trimmingCharacters(in: .whitespacesAndNewlines)
        result.categoryID = categoryID
        result.additionalCategoryIDs = categories
            .map(\.id)
            .filter { additionalCategoryIDs.contains($0) && $0 != categoryID }
        result.kind = kind; result.targetMinutes = targetMinutes; result.weekdayMask = weekdayMask
        // Written in a stable order so the primary source is predictable.
        result.completionSources = HabitGoalCompletionSource.allCases
            .filter { completionSources.contains($0) }
        // Keep one todo as the primary id so goals saved before multi-select
        // still read correctly; the rest ride along in additionalPlanIDs.
        let orderedPlanIDs = completionCandidates.map(\.id).filter { selectedPlanIDs.contains($0) }
        if !countsAnyTodoSource {
            result.completionPlanID = nil
            result.additionalPlanIDs = []
        } else {
            result.completionPlanID = orderedPlanIDs.first
            result.additionalPlanIDs = Array(orderedPlanIDs.dropFirst())
        }
        result.completionPeriod = completionPeriod; result.completionEveryN = max(1, completionEveryN); result.customColorHex = customColorHex
        result.startDate = hasStartDate ? Calendar.current.startOfDay(for: startDate) : nil
        result.endDate = hasEndDate ? Calendar.current.startOfDay(for: max(endDate, hasStartDate ? startDate : endDate)) : nil
        result.warningEnabled = warningEnabled && kind != .monthlyCompletionCount
        let timeParts = Calendar.current.dateComponents([.hour, .minute], from: warningTime)
        result.warningMinuteOfDay = (timeParts.hour ?? 20) * 60 + (timeParts.minute ?? 0)
        result.warningLeadMinutes = min(max(1, targetMinutes), max(1, warningLeadMinutes))
        onSave(result)
        guard result.warningEnabled else {
            dismiss()
            return
        }
        isSaving = true
        Task { @MainActor in
            let granted = await GoalReminderService.requestAuthorizationAndSchedule(in: context)
            isSaving = false
            if granted {
                dismiss()
            } else {
                notificationPermissionDenied = true
            }
        }
    }

    private func warningDate(for minuteOfDay: Int) -> Date {
        Calendar.current.date(
            bySettingHour: minuteOfDay / 60,
            minute: minuteOfDay % 60,
            second: 0,
            of: .now
        ) ?? .now
    }

    private var minimumWarningExplanation: String {
        switch kind {
        case .dailyMinimum: return "到这个时间仍未达到每日最低时长时提醒。"
        case .weeklyDayMinimum: return "在生效日到这个时间仍未达到最低时长时提醒。"
        case .weeklyTotal: return "每周最后一天到这个时间仍未达到本周目标时提醒。"
        case .monthlyTotal: return "每月最后一天到这个时间仍未达到本月目标时提醒。"
        case .dailyMaximum, .monthlyCompletionCount: return ""
        }
    }

    private var targetLabel: String {
        kind == .monthlyCompletionCount ? "目标次数：\(targetMinutes) 次" : "目标时长：\(targetMinutes) 分"
    }

    private var targetUnitLabel: String {
        kind == .monthlyCompletionCount ? "目标次数" : "目标分钟"
    }

    private var completionCandidates: [PlanEntry] {
        plans.filter { plan in
            let isIrregular = IrregularPlanService.isIrregular(plan)
            let isRecurring = PlanCompletionService.isRecurring(plan) && !isIrregular
            if completionSources.contains(.recurringTodo), isRecurring { return true }
            if completionSources.contains(.irregularTodo), isIrregular { return true }
            return false
        }
    }

    private var countsAnyTodoSource: Bool {
        completionSources.contains(.recurringTodo) || completionSources.contains(.irregularTodo)
    }
}

/// Multi-select list of the categories a goal counts on top of its primary one.
private struct ExtraCategoryPicker: View {
    let categories: [Category]
    let primaryID: UUID?
    @Binding var selected: Set<UUID>

    var body: some View {
        List {
            Section {
                ForEach(categories.filter { $0.id != primaryID }) { category in
                    Button {
                        if selected.contains(category.id) {
                            selected.remove(category.id)
                        } else {
                            selected.insert(category.id)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(Color(hex: category.colorHex))
                                .frame(width: 12, height: 12)
                            Text(category.name)
                                .foregroundStyle(.primary)
                            Spacer()
                            if selected.contains(category.id) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            } footer: {
                Text("这些分类的时间会和主分类一起计入这个目标。")
            }
        }
        .navigationTitle("同时统计")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Multi-select list of the todos a goal counts.
private struct PlanSourcePicker: View {
    let plans: [PlanEntry]
    @Binding var selected: Set<UUID>

    var body: some View {
        List {
            Section {
                if plans.isEmpty {
                    Text("这个类型下还没有待办")
                        .foregroundStyle(.secondary)
                }
                ForEach(plans) { plan in
                    Button {
                        if selected.contains(plan.id) {
                            selected.remove(plan.id)
                        } else {
                            selected.insert(plan.id)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Circle()
                                .fill(Color(hex: plan.category?.colorHex ?? "#8B8F97"))
                                .frame(width: 12, height: 12)
                            Text(plan.todo.isEmpty ? (plan.category?.name ?? "未命名待办") : plan.todo)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            Spacer()
                            if selected.contains(plan.id) {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            } footer: {
                Text("选中的待办会一起计入这个目标。")
            }
        }
        .navigationTitle("统计的待办")
        .navigationBarTitleDisplayMode(.inline)
    }
}
