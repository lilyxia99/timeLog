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

    private var medals: [Medal] { MedalService.medals(for: goal, in: allMedals) }

    var body: some View {
        // Pushed, not presented: a `.sheet` attached to a `Section` is
        // presented from a view the Form re-parents, and holding a `Medal` in
        // a `.sheet(item:)` binding blows up the moment that medal is deleted
        // — SwiftUI reads its id again on a model that no longer exists.
        // A NavigationLink sidesteps both, and the editor gets a full screen.
        Section("奖章") {
            ForEach(medalStates, id: \.medal.id) { state in
                NavigationLink {
                    MedalEditorView(goal: goal, medal: state.medal)
                } label: {
                    MedalProgressRow(medal: state.medal, progress: state.progress)
                }
            }
            .onDelete { offsets in
                for medal in offsets.map({ medals[$0] }) { context.delete(medal) }
                try? context.save()
                WidgetRefresher.saveAndSyncGoalWidgets(context)
            }

            NavigationLink {
                MedalEditorView(goal: goal, nextSortOrder: medals.count)
            } label: {
                Label("添加奖章", systemImage: "plus")
            }
        }
    }

    private var medalStates: [(medal: Medal, progress: MedalService.Progress)] {
        let points = MedalService.history(
            for: goal, entries: entries, plans: plans, completions: completions
        )
        return medals.map { ($0, MedalService.progress(for: $0, history: points)) }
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
                Text(medal.requirement == .streak
                     ? "\(medal.requirement.title) \(medal.amount)"
                     : "\(medal.window.shortTitle)\(medal.requirement.title) \(medal.amount)")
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
    @State private var amount = 7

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
                    ForEach(MedalWindow.allCases) { Text($0.title).tag($0) }
                }
                Picker("统计", selection: $requirement) {
                    ForEach(availableRequirements) { Text(measureTitle($0)).tag($0) }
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
            window = MedalOptions.resolvedWindow(medal.window, for: goal, requirement: medal.requirement)
            amount = medal.amount
        }
        // Switching type can invalidate the window (and vice versa): "累计达成"
        // needs a window bigger than the goal's own period.
        .onChange(of: requirement) { _, newRequirement in
            window = MedalOptions.resolvedWindow(window, for: goal, requirement: newRequirement)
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
        
        case .totalAmount: return "\(window.shortTitle)\(unit == "次" ? "次数" : "分钟")"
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
        result.amount = max(1, amount)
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
    let goal: HabitGoal
    let medals: [Medal]
    let entries: [TimeEntry]
    let plans: [PlanEntry]
    let completions: [PlanCompletion]
    let color: Color

    private var states: [(medal: Medal, progress: MedalService.Progress)] {
        // The history is the expensive part and every medal here shares one
        // goal, so it is built once.
        let points = MedalService.history(
            for: goal, entries: entries, plans: plans, completions: completions
        )
        return medals.map { ($0, MedalService.progress(for: $0, history: points)) }
    }

    var body: some View {
        let states = states
        let earned = states.filter(\.progress.earned).count
        let next = states.filter { !$0.progress.earned }.max { $0.progress.fraction < $1.progress.fraction }

        HStack(spacing: 6) {
            // Scrolls rather than wrapping, so a goal with many medals never
            // stretches the card.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(states, id: \.medal.id) { state in
                        Text(state.medal.icon)
                            .font(.system(size: 17))
                            .opacity(state.progress.earned ? 1 : 0.28)
                            .accessibilityLabel(
                                "\(state.medal.title)：\(state.progress.earned ? "已获得" : state.progress.text)"
                            )
                    }
                }
                .padding(.vertical, 1)
            }

            Spacer(minLength: 0)

            if let next {
                Text("\(next.medal.title) \(next.progress.text)")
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
