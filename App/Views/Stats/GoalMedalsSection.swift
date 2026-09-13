import SwiftUI
import SwiftData

/// The 奖章 section inside the goal editor: define awards for this goal and
/// see how close each one is.
struct GoalMedalsSection: View {
    let goal: HabitGoal
    @Environment(\.modelContext) private var context
    @Query private var allMedals: [Medal]
    @Query private var entries: [TimeEntry]
    @Query private var plans: [PlanEntry]
    @Query private var completions: [PlanCompletion]
    @State private var progressByMedalID: [UUID: MedalService.Progress] = [:]

    private var medals: [Medal] { MedalService.medals(for: goal, in: allMedals) }

    var body: some View {
        // Pushed, not presented: a `.sheet` attached to a `Section` is
        // presented from a view the Form re-parents, and holding a `Medal` in
        // a `.sheet(item:)` binding blows up the moment that medal is deleted
        // — SwiftUI reads its id again on a model that no longer exists.
        // A NavigationLink sidesteps both, and the editor gets a full screen.
        Section("奖章") {
            if medals.isEmpty || hasCalculatedProgress {
                ForEach(medals) { medal in
                    NavigationLink {
                        MedalEditorView(goal: goal, medal: medal)
                    } label: {
                        MedalProgressRow(
                            medal: medal,
                            progress: progressByMedalID[medal.id]
                                ?? MedalService.Progress(current: 0, target: medal.amount)
                        )
                    }
                }
                .onDelete { offsets in
                    for medal in offsets.map({ medals[$0] }) { context.delete(medal) }
                    try? context.save()
                    WidgetRefresher.saveAndSyncGoalWidgets(context)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在计算奖章进度…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            NavigationLink {
                MedalEditorView(goal: goal, nextSortOrder: medals.count)
            } label: {
                Label("添加奖章", systemImage: "plus")
            }
        }
        .task(id: progressInputKey) {
            await calculateProgressAfterFirstFrame()
        }
    }

    private var hasCalculatedProgress: Bool {
        !medals.isEmpty && medals.allSatisfy { progressByMedalID[$0.id] != nil }
    }

    /// Changing any count or medal rule invalidates the lightweight local
    /// result. Editing an old time block reopens this screen with a new view,
    /// which also starts a fresh calculation.
    private var progressInputKey: String {
        let medalRules = medals.map { "\($0.id.uuidString):\($0.requirementRaw):\($0.windowRaw):\($0.amountComparisonRaw):\($0.amount):\($0.secondaryComparisonRaw):\($0.secondaryAmount):\($0.conditionOperatorRaw)" }
            .joined(separator: "|")
        return "\(goal.id.uuidString)-\(entries.count)-\(plans.count)-\(completions.count)-\(medalRules)"
    }

    @MainActor
    private func calculateProgressAfterFirstFrame() async {
        guard !medals.isEmpty else {
            progressByMedalID = [:]
            return
        }
        // Navigation is allowed to complete before the 400-bucket history
        // calculation begins.
        await Task.yield()
        guard !Task.isCancelled else { return }
        let points = MedalService.history(
            for: goal, entries: entries, plans: plans, completions: completions
        )
        guard !Task.isCancelled else { return }
        progressByMedalID = Dictionary(
            uniqueKeysWithValues: medals.map { ($0.id, MedalService.progress(for: $0, history: points)) }
        )
    }
}

/// One medal with its bar — used in the editor list.
struct MedalProgressRow: View {
    let medal: Medal
    let progress: MedalService.Progress

    var body: some View {
        HStack(spacing: 10) {
            Text(medal.icon)
                .font(.system(size: 22))
                .opacity(progress.earned ? 1 : 0.35)
                .frame(width: 30)

            VStack(alignment: .leading, spacing: 3) {
                Text(medal.title.isEmpty ? "未命名奖章" : medal.title)
                    .font(.callout)
                    .foregroundStyle(.primary)
                Text(summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !progress.earned {
                    ProgressView(value: progress.fraction)
                }
            }

            Spacer(minLength: 6)

            if progress.earned {
                Image(systemName: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            } else {
                Text(progress.text)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    private var summary: String {
        if medal.requirement == .streak { return "\(medal.requirement.title) \(medal.amount)" }
        if medal.requirement == .totalAmount, medal.amountComparison == .atMost {
            let primary = "\(medal.window.shortTitle)\(medal.amountComparison.title) \(medal.amount)"
            guard medal.hasSecondaryCondition else { return primary }
            return "\(primary) \(medal.conditionOperator.title) \(medal.secondaryComparison.title) \(medal.secondaryAmount)"
        }
        if medal.requirement == .totalAmount, medal.hasSecondaryCondition {
            return "\(medal.window.shortTitle)\(medal.amountComparison.title) \(medal.amount) \(medal.conditionOperator.title) \(medal.secondaryComparison.title) \(medal.secondaryAmount)"
        }
        return "\(medal.window.shortTitle)\(medal.requirement.title) \(medal.amount)"
    }
}

/// Create or edit one medal. Pushed onto the goal editor's navigation stack.
private struct MedalEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let goal: HabitGoal
    var medal: Medal?
    var nextSortOrder: Int = 0

    @State private var title = ""
    @State private var icon = "🏅"
    @State private var requirement: MedalRequirement = .streak
    @State private var window: MedalWindow = .allTime
    @State private var amountComparison: MedalAmountComparison = .atLeast
    @State private var amount = 7
    @State private var hasSecondaryCondition = false
    @State private var secondaryComparison: MedalAmountComparison = .atMost
    @State private var secondaryAmount = 60
    @State private var conditionOperator: MedalConditionOperator = .and

    /// A small palette beats a free-text emoji field, which would open the
    /// keyboard just to type one character.
    private let iconChoices = ["🏅", "🥇", "🔥", "🌱", "⭐️", "💎", "🎯", "🏆", "📚", "🧗", "🌙", "☀️"]

    private var unit: String {
        requirement.unit(countsCompletions: HabitGoalTrend.countsCompletions(goal))
    }

    private var periodName: String {
        switch HabitGoalTrend.granularity(for: goal) {
        case .day: return "天"
        case .week: return "周"
        case .month: return "月"
        }
    }

    var body: some View {
        Form {
            Section("奖章") {
                TextField("名称，例如：连续七天", text: $title)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6),
                    spacing: 6
                ) {
                    ForEach(iconChoices, id: \.self) { choice in
                        Text(choice)
                            .font(.system(size: 24))
                            .frame(maxWidth: .infinity)
                            .frame(height: 40)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(icon == choice ? Color.accentColor.opacity(0.18) : Color.clear)
                            )
                            .onTapGesture { icon = choice }
                    }
                }
                .padding(.vertical, 2)
            }

            Section {
                // Range first, then what to measure inside it: the range is
                // the decision people make first ("单日超额" vs "这一周"), and
                // it decides which measures are even meaningful.
                Picker("范围", selection: $window) {
                    ForEach(availableWindows) { Text($0.title).tag($0) }
                }
                Picker("统计", selection: $requirement) {
                    ForEach(availableRequirements) { Text(measureTitle($0)).tag($0) }
                }
                if requirement == .totalAmount {
                    Picker("比较方式", selection: $amountComparison) {
                        ForEach(MedalOptions.amountComparisons(for: goal)) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    Toggle("组合另一条数量条件", isOn: $hasSecondaryCondition)
                    if hasSecondaryCondition {
                        Picker("组合方式", selection: $conditionOperator) {
                            ForEach(MedalConditionOperator.allCases) { Text($0.title).tag($0) }
                        }
                        Picker("第二条件", selection: $secondaryComparison) {
                            ForEach(MedalOptions.amountComparisons(for: goal)) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        HStack(spacing: 10) {
                            Text("第二条件\(unit == "次" ? "次数" : "分钟")")
                            Spacer()
                            Button { secondaryAmount = max(1, secondaryAmount - 1) } label: { Image(systemName: "minus") }
                                .buttonStyle(.bordered)
                            TextField("数量", value: $secondaryAmount, format: .number)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.center)
                                .frame(width: 64)
                                .textFieldStyle(.roundedBorder)
                            Button { secondaryAmount = min(100_000, secondaryAmount + 1) } label: { Image(systemName: "plus") }
                                .buttonStyle(.bordered)
                        }
                        Text("两条数量条件使用同一个\(window.title)，可组合成范围，例如「至少 30 且不多于 60 分钟」。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 10) {
                    Text(amountLabel)
                    Spacer()
                    Button { amount = max(1, amount - 1) } label: { Image(systemName: "minus") }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("减少")
                    TextField("数量", value: $amount, format: .number)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.center)
                        .frame(width: 64)
                        .textFieldStyle(.roundedBorder)
                    Button { amount = min(100_000, amount + 1) } label: { Image(systemName: "plus") }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("增加")
                }
            } header: {
                Text("条件")
            } footer: {
                Text(requirementExplanation)
            }

            if medal != nil {
                Button("删除奖章", role: .destructive) { delete() }
            }
        }
        .navigationTitle(medal == nil ? "新奖章" : "编辑奖章")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onAppear {
            guard let medal else {
                window = MedalOptions.resolvedWindow(window, for: goal, requirement: requirement)
                return
            }
            title = medal.title
            icon = medal.icon
            requirement = medal.requirement
            amountComparison = medal.amountComparison
            hasSecondaryCondition = medal.hasSecondaryCondition
            secondaryComparison = medal.secondaryComparison
            secondaryAmount = medal.secondaryAmount == 0 ? 60 : medal.secondaryAmount
            conditionOperator = medal.conditionOperator
            window = MedalOptions.resolvedWindow(medal.window, for: goal, requirement: medal.requirement, comparison: medal.amountComparison)
            amount = medal.amount
        }
        // Switching type can invalidate the window (and vice versa): "累计达成"
        // needs a window bigger than the goal's own period.
        .onChange(of: requirement) { _, newRequirement in
            if newRequirement != .totalAmount { hasSecondaryCondition = false }
            window = MedalOptions.resolvedWindow(window, for: goal, requirement: newRequirement, comparison: windowComparison)
        }
        .onChange(of: amountComparison) { _, newComparison in
            window = MedalOptions.resolvedWindow(window, for: goal, requirement: requirement, comparison: windowComparison)
        }
        .onChange(of: secondaryComparison) { _, _ in
            window = MedalOptions.resolvedWindow(window, for: goal, requirement: requirement, comparison: windowComparison)
        }
        .onChange(of: hasSecondaryCondition) { _, _ in
            window = MedalOptions.resolvedWindow(window, for: goal, requirement: requirement, comparison: windowComparison)
        }
        .onChange(of: window) { _, newWindow in
            let allowed = MedalOptions.requirements(for: goal, window: newWindow)
            if !allowed.contains(requirement) {
                // Prefer the amount: it is the one measure every window
                // supports, and "单日超额" is the common case.
                requirement = allowed.contains(.totalAmount) ? .totalAmount : (allowed.first ?? requirement)
            }
        }
    }

    /// Only the combinations that measure something — see `MedalOptions`.
    private var availableRequirements: [MedalRequirement] {
        MedalOptions.requirements(for: goal, window: window)
    }

    private var availableWindows: [MedalWindow] {
        MedalOptions.windows(for: goal, requirement: requirement, comparison: windowComparison)
    }

    private var windowComparison: MedalAmountComparison {
        hasSecondaryCondition && secondaryComparison == .atMost ? .atMost : amountComparison
    }

    /// Names the measure in the goal's own units, so "累计时长" and
    /// "达成天数" read as the different things they are.
    private func measureTitle(_ requirement: MedalRequirement) -> String {
        switch requirement {
        case .streak: return "连续达成\(periodName)数"
        case .totalMet: return "达成\(periodName)数"
        case .totalAmount: return unit == "次" ? "完成次数" : "时长（分钟）"
        }
    }

    private var amountLabel: String {
        switch requirement {
        case .streak: return "连续\(periodName)数"
        case .totalMet: return "\(window.shortTitle)达成\(periodName)数"
        
        case .totalAmount:
            let suffix = unit == "次" ? "次数" : "分钟"
            return amountComparison == .atMost ? "\(window.shortTitle)\(suffix)上限" : "\(window.shortTitle)\(suffix)"
        }
    }

    private var requirementExplanation: String {
        switch requirement {
        case .streak:
            return "连续 \(amount) 个\(periodName)达成目标就能拿到。中断一次就要重新开始。"
        case .totalMet:
            switch window {
            case .allTime:
                return "累计达成 \(amount) 个\(periodName)就能拿到，不需要连续。"
            case .day, .week, .month:
                return "只要有\(windowName)达成了 \(amount) 个\(periodName)，就能拿到。"
            }
        case .totalAmount:
            if hasSecondaryCondition {
                return "在同一个\(windowName)内，实际数量需要满足两条条件：\(amountComparison.title) \(amount) \(unit)，\(conditionOperator.title) \(secondaryComparison.title) \(secondaryAmount) \(unit)。"
            }
            if amountComparison == .atMost {
                return "只要有\(windowName)记录不多于 \(amount) \(unit)，就能拿到。"
            }
            switch window {
            case .allTime:
                return "累计记录满 \(amount) \(unit)就能拿到。"
            case .day, .week, .month:
                return "只要有\(windowName)记录满了 \(amount) \(unit)，就能拿到 —— 即使目标本身要求得更少。"
            }
        }
    }

    /// "某一天" / "某一周" / "某一个月", for use mid-sentence.
    private var windowName: String {
        switch window {
        case .allTime: return ""
        case .day: return "某一天"
        case .week: return "某一周"
        case .month: return "某一个月"
        }
    }

    private func save() {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let isNew = medal == nil
        let result = medal ?? Medal(goalID: goal.id, title: trimmed, sortOrder: nextSortOrder)
        result.title = trimmed
        result.icon = icon
        result.requirement = requirement
        result.window = requirement == .streak ? .allTime : window
        result.amountComparison = requirement == .totalAmount ? amountComparison : .atLeast
        result.amount = max(1, amount)
        result.secondaryAmount = requirement == .totalAmount && hasSecondaryCondition ? max(1, secondaryAmount) : 0
        result.secondaryComparison = secondaryComparison
        result.conditionOperator = conditionOperator
        // The stamp is re-derived from history, so a changed condition must not
        // keep an award that is no longer deserved.
        result.earnedAt = nil
        if isNew { context.insert(result) }
        try? context.save()
        WidgetRefresher.saveAndSyncGoalWidgets(context)
        dismiss()
    }

    private func delete() {
        guard let medal else { return }
        // Leave the screen first: deleting while this view still reads the
        // model is exactly how a deleted @Model gets touched after the fact.
        dismiss()
        context.delete(medal)
        try? context.save()
        WidgetRefresher.saveAndSyncGoalWidgets(context)
    }
}

/// The compact medal row on a goal card: earned ones in colour, the rest
/// dimmed, with the closest unearned one showing its progress.
struct GoalMedalStrip: View {
    let medals: [Medal]
    let color: Color

    var body: some View {
        // `earnedAt` is refreshed in the background when the goals page
        // opens. Using it here keeps the card overview immediate instead of
        // calculating a 400-period history for every visible goal card.
        let earned = medals.filter { $0.earnedAt != nil }.count
        let next = medals.first { $0.earnedAt == nil }

        HStack(spacing: 6) {
            // Scrolls rather than wrapping, so a goal with many medals never
            // stretches the card.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(medals) { medal in
                        Text(medal.icon)
                            .font(.system(size: 17))
                            .opacity(medal.earnedAt == nil ? 0.28 : 1)
                            .accessibilityLabel(
                                "\(medal.title)：\(medal.earnedAt == nil ? "未获得" : "已获得")"
                            )
                    }
                }
                .padding(.vertical, 1)
            }

            Spacer(minLength: 0)

            if let next {
                Text("下一枚：\(next.title)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("\(earned) 枚全获得")
                    .font(.system(size: 10))
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
        }
    }
}
