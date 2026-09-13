import SwiftUI
import SwiftData

/// One row of the merged plan+memo todo list.
private struct TodoRow {
    enum Kind {
        case plan(DisplayedPlanOccurrence)
        case memo(Memo)
        case subscribed(SubscribedTodo)
    }

    let key: String
    let kind: Kind
    let item: TodoOrdering.Item
}

private enum TodoListSection: Hashable {
    case remaining
    case completed
    case repeating

    var title: String {
        switch self {
        case .remaining: return "未完成"
        case .completed: return "已完成"
        case .repeating: return "重复／不定期"
        }
    }
}

private struct DisplayedPlanOccurrence: Identifiable {
    let plan: PlanEntry
    let day: Date

    var id: String {
        "\(plan.id.uuidString)-\(day.timeIntervalSinceReferenceDate)"
    }
}

struct PlanTodoListView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allPlans: [PlanEntry]
    @Query private var allMemos: [Memo]
    @Query private var allEntries: [TimeEntry]
    @Query private var allCompletions: [PlanCompletion]
    @Query private var allSubscribedTodos: [SubscribedTodo]
    @Query private var allScheduleSegments: [PlanScheduleSegment]
    @Query private var allIrregularOccurrences: [IrregularOccurrence]
    @Query private var allSkippedOccurrences: [PlanSkippedOccurrence]
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost
    @State private var detailSubscribedTodo: SubscribedTodo?
    @Query private var allSubscriptions: [CalendarSubscription]

    @State private var expandedPlanID: UUID?
    @AppStorage("planTodoShowAll") private var showAllTodos = false
    @State private var planNotesFocusRequests: [UUID: Int] = [:]
    @State private var expandedCompletionGroups: Set<UUID> = []

    @State private var showNextCategorySheet = false
    @State private var convertingMemo: Memo?
    /// Long-press any rows to enter a lightweight selection set, then mark all
    /// selected tasks complete in one deliberate action.
    @State private var bulkSelection: Set<String> = []
    @State private var bulkSelectionMode = false
    @AppStorage("planTodo.day.remainingExpanded") private var dayRemainingExpanded = true
    @AppStorage("planTodo.day.repeatingExpanded") private var dayRepeatingExpanded = true
    @AppStorage("planTodo.day.completedExpanded") private var dayCompletedExpanded = true
    @AppStorage("planTodo.all.remainingExpanded") private var allRemainingExpanded = true
    @AppStorage("planTodo.all.repeatingExpanded") private var allRepeatingExpanded = true
    @AppStorage("planTodo.all.completedExpanded") private var allCompletedExpanded = true

    private var displayedPlanOccurrences: [DisplayedPlanOccurrence] {
        let occurrences: [DisplayedPlanOccurrence]
        if showAllTodos {
            let today = Calendar.current.startOfDay(for: .now)
            occurrences = allPlans.map { plan in
                let occurrenceDay = PlanCompletionService.isRecurring(plan)
                    ? PlanCompletionService.activeOccurrenceDay(
                        for: plan,
                        today: today,
                        completions: allCompletions
                    )
                    : Calendar.current.startOfDay(for: plan.date)
                return DisplayedPlanOccurrence(plan: plan, day: occurrenceDay)
            }
        } else {
            // Irregular series have no schedule, so they are merged in from the
            // days they were actually recorded on rather than computed.
            occurrences = PlanDayList.sortedPlans(
                on: day,
                plans: allPlans,
                skipped: allSkippedOccurrences,
                irregular: allIrregularOccurrences
            ).map {
                DisplayedPlanOccurrence(plan: $0, day: Calendar.current.startOfDay(for: day))
            }
        }
        return occurrences.sorted {
            if $0.day == $1.day { return $0.plan.startMin < $1.plan.startMin }
            return $0.day < $1.day
        }
    }

    private var dayMemos: [Memo] {
        visibleMemos.sorted { $0.date < $1.date }
    }

    /// Plans and memos interleaved into one list: pending first, then the
    /// completed ones newest-completion-first.
    private var orderedTodoRows: [TodoRow] {
        let planRows = displayedPlanOccurrences.enumerated().map { index, occurrence in
            TodoRow(
                key: "plan-\(occurrence.plan.id)-\(occurrence.day.timeIntervalSince1970)",
                kind: .plan(occurrence),
                item: TodoOrdering.Item(
                    id: occurrence.plan.id,
                    isDone: isDone(occurrence),
                    completedAt: PlanCompletionService.completionDate(
                        for: occurrence.plan,
                        on: occurrence.day,
                        completions: allCompletions
                    ),
                    sortKey: Double(index)
                )
            )
        }
        let memoRows = dayMemos.enumerated().map { index, memo in
            TodoRow(
                key: "memo-\(memo.id)",
                kind: .memo(memo),
                item: TodoOrdering.Item(
                    id: memo.id,
                    isDone: memo.done,
                    completedAt: memo.completedAt,
                    // Memos sort after plans among the pending group.
                    sortKey: Double(planRows.count + index)
                )
            )
        }
        let subscribedRows = daySubscribedTodos.enumerated().map { index, todo in
            TodoRow(
                key: "sub-\(todo.id)",
                kind: .subscribed(todo),
                item: TodoOrdering.Item(
                    id: todo.id,
                    isDone: todo.done,
                    completedAt: todo.completedAt,
                    sortKey: Double(planRows.count + memoRows.count + index)
                )
            )
        }
        let all = planRows + memoRows + subscribedRows
        let byID = Dictionary(all.map { ($0.item.id, $0) }, uniquingKeysWith: { a, _ in a })
        return TodoOrdering.sorted(all.map(\.item)).compactMap { byID[$0.id] }
    }

    private var repeatingTodoRows: [TodoRow] {
        orderedTodoRows.filter { isRepeating($0) }
    }

    private var remainingTodoRows: [TodoRow] {
        orderedTodoRows.filter { !$0.item.isDone && !isRepeating($0) }
    }

    private var completedTodoRows: [TodoRow] {
        orderedTodoRows.filter { $0.item.isDone && !isRepeating($0) }
    }

    private var isBulkSelecting: Bool { bulkSelectionMode }

    private func isRepeating(_ row: TodoRow) -> Bool {
        switch row.kind {
        case .plan(let occurrence):
            return PlanCompletionService.isRecurring(occurrence.plan)
                || IrregularPlanService.isIrregular(occurrence.plan)
        case .subscribed(let todo):
            return !todo.recurrenceID.isEmpty
        case .memo:
            return false
        }
    }

    private func isSectionExpanded(_ section: TodoListSection) -> Binding<Bool> {
        Binding(
            get: {
                switch (showAllTodos, section) {
                case (false, .remaining): return dayRemainingExpanded
                case (false, .repeating): return dayRepeatingExpanded
                case (false, .completed): return dayCompletedExpanded
                case (true, .remaining): return allRemainingExpanded
                case (true, .repeating): return allRepeatingExpanded
                case (true, .completed): return allCompletedExpanded
                }
            },
            set: { isExpanded in
                switch (showAllTodos, section) {
                case (false, .remaining): dayRemainingExpanded = isExpanded
                case (false, .repeating): dayRepeatingExpanded = isExpanded
                case (false, .completed): dayCompletedExpanded = isExpanded
                case (true, .remaining): allRemainingExpanded = isExpanded
                case (true, .repeating): allRepeatingExpanded = isExpanded
                case (true, .completed): allCompletedExpanded = isExpanded
                }
            }
        )
    }

    /// Events pulled in from subscribed calendars. In the all-todos list,
    /// calendar feeds only keep active and future events; Notion deliberately
    /// keeps every filtered database task so its history remains actionable.
    private var daySubscribedTodos: [SubscribedTodo] {
        let calendar = Calendar.current
        let visible: [SubscribedTodo]
        if showAllTodos {
            let today = calendar.startOfDay(for: .now)
            let futureSystemEvents = allSubscribedTodos.filter { todo in
                if isNotion(todo) { return true }
                // A multi-day event remains relevant until its last calendar
                // day has passed, rather than disappearing on its start day.
                let lastDay = calendar.startOfDay(for: todo.endDate ?? todo.date)
                return lastDay >= today
            }
            // A recurring system event is materialised once per occurrence so
            // it can still be drawn on every future day. The all-todos list
            // should be less noisy: retain just the nearest occurrence.
            let recurringKeys: Set<String> = Set(
                futureSystemEvents.compactMap { todo in
                    guard !isNotion(todo), !todo.recurrenceID.isEmpty else { return nil }
                    return "\(todo.subscriptionID.uuidString):\(todo.recurrenceID)"
                }
            )
            var firstRecurringIDs = Set<String>()
            visible = futureSystemEvents.filter { todo in
                let key = "\(todo.subscriptionID.uuidString):\(todo.recurrenceID)"
                guard recurringKeys.contains(key) else { return true }
                return firstRecurringIDs.insert(key).inserted
            }
        } else {
            visible = allSubscribedTodos.filter { calendar.isDate($0.date, inSameDayAs: day) }
        }
        return visible.sorted { ($0.startMin, $0.title) < ($1.startMin, $1.title) }
    }

    private func isNotion(_ todo: SubscribedTodo) -> Bool {
        allSubscriptions.first { $0.id == todo.subscriptionID }?.source == NotionCalendarService.source
    }

    /// Long-running irregular series (备课、背菜…) that today's list can adopt.
    private var irregularSeries: [PlanEntry] {
        IrregularPlanService.series(in: allPlans)
            .sorted { $0.todo < $1.todo }
    }

    /// Name plus how much time the series has accrued, so picking one is not
    /// guesswork when several share a category.
    private func irregularMenuLabel(_ series: PlanEntry) -> String {
        let name = series.todo.isEmpty ? (series.category?.name ?? "未命名") : series.todo
        let occurrences = allIrregularOccurrences.filter { $0.planID == series.id }.count
        return occurrences > 0 ? "\(name)（已 \(occurrences) 次）" : name
    }

    private func adoptIrregular(_ series: PlanEntry) {
        IrregularPlanService.adopt(
            series: series,
            on: day,
            startMin: series.startMin,
            endMin: series.endMin,
            occurrences: allIrregularOccurrences,
            in: context
        )
        WidgetRefresher.saveAndSyncWidgets(context)
    }

    private var visibleMemos: [Memo] {
        showAllTodos ? allMemos : allMemos.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
    }

    private var runningEntry: TimeEntry? {
        TrackingService.runningEntry(in: context)
    }

    private var recurringPlansWithHistory: [PlanEntry] {
        allPlans
            .filter { PlanCompletionService.isRecurring($0) }
            .filter { !PlanCompletionService.completedDates(for: $0, completions: allCompletions).isEmpty }
            .sorted { lhs, rhs in
                let l = PlanCompletionService.completedDates(for: lhs, completions: allCompletions).first ?? .distantPast
                let r = PlanCompletionService.completedDates(for: rhs, completions: allCompletions).first ?? .distantPast
                return l > r
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("范围", selection: $showAllTodos) {
                Text("当日").tag(false)
                Text("全部").tag(true)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.top, 6)

            if isBulkSelecting {
                HStack(spacing: 10) {
                    Text("已选择 \(bulkSelection.count) 项")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("取消") {
                        bulkSelection.removeAll()
                        bulkSelectionMode = false
                    }
                        .font(.caption)
                    Button("完成这些任务") { completeSelectedTodos() }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(bulkSelection.isEmpty)
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.08))
            }

            HStack(spacing: 10) {
                addButton("+ 备忘/待办") {
                    context.insert(Memo(date: Calendar.current.startOfDay(for: day)))
                    WidgetRefresher.saveAndSyncWidgets(context)
                }
                addButton("+ 时间块待办") {
                    let plan = PlanEntry(
                        category: categories.first,
                        date: Calendar.current.startOfDay(for: day),
                        startMin: 9 * 60,
                        endMin: 10 * 60
                    )
                    context.insert(plan)
                    WidgetRefresher.saveAndSyncWidgets(context)
                    expandedPlanID = plan.id
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            // Ongoing irregular todos (备课、背菜…) can be dropped onto today
            // instead of creating a fresh one-off, so their time keeps
            // accruing to the same series.
            if !irregularSeries.isEmpty {
                Menu {
                    ForEach(irregularSeries) { series in
                        Button {
                            adoptIrregular(series)
                        } label: {
                            Text(irregularMenuLabel(series))
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                        Text("今天做一个不定期待办")
                        Image(systemName: "chevron.down")
                    }
                    .font(.caption)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color(.systemGray4))
                    )
                }
                .padding(.horizontal)
                .padding(.bottom, 6)
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    todoSection(.remaining, rows: remainingTodoRows)
                    todoSection(.repeating, rows: repeatingTodoRows) {
                        if showAllTodos {
                            ForEach(recurringPlansWithHistory) { plan in
                                completedHistoryGroup(plan)
                            }
                        }
                    }
                    todoSection(.completed, rows: completedTodoRows)

                    if orderedTodoRows.isEmpty {
                        Text("这一天没有计划，切换到「计划」视图创建")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
        }
        .sheet(isPresented: $showNextCategorySheet) {
            CategoryPickerSheet(
                title: "停止当前记录后，接下来记录哪个分类？",
                categories: categories,
                onPick: { category in
                    showNextCategorySheet = false
                    // Backdate to where the previous block ended, so the
                    // seconds spent choosing a category don't come back as an
                    // "未记录" hole in the timeline.
                    TrackingService.startContinuingPrevious(
                        category: category,
                        in: context,
                        onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
                    )
                    WidgetRefresher.refreshAll(context: context)
                },
                onCancel: {
                    showNextCategorySheet = false
                    WidgetRefresher.refreshAll(context: context)
                }
            )
        }
        .sheet(item: $detailSubscribedTodo) { todo in
            SubscribedTodoDetailView(todo: todo)
        }
        .sheet(item: $convertingMemo) { memo in
            MemoToTimeBlockSheet(
                memo: memo,
                day: day,
                defaultStartMin: MemoConversion.endOfLastBlockMinute(day: day, in: context)
            )
        }
    }

    private func addButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(Color(.systemGray4))
                )
        }
        .buttonStyle(.plain)
    }

    private func todoSection(_ section: TodoListSection, rows: [TodoRow]) -> some View {
        todoSection(section, rows: rows) { EmptyView() }
    }

    private func todoSection<Supplementary: View>(
        _ section: TodoListSection,
        rows: [TodoRow],
        @ViewBuilder supplementary: @escaping () -> Supplementary
    ) -> some View {
        DisclosureGroup(isExpanded: isSectionExpanded(section)) {
            VStack(spacing: 8) {
                ForEach(rows, id: \.key) { row in
                    selectableTodoRow(row)
                }
                supplementary()
            }
            .padding(.top, 2)
        } label: {
            HStack(spacing: 6) {
                Text(section.title)
                    .font(.caption.weight(.semibold))
                Text("\(rows.count)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.vertical, 4)
        }
        .tint(.primary)
        .padding(.horizontal, 2)
    }

    @ViewBuilder
    private func selectableTodoRow(_ row: TodoRow) -> some View {
        Group {
            switch row.kind {
            case .plan(let occurrence):
                planRow(occurrence.plan, occurrenceDay: occurrence.day, selectionKey: row.key)
            case .memo(let memo):
                memoRow(memo, selectionKey: row.key)
            case .subscribed(let todo):
                subscribedRow(todo, selectionKey: row.key)
            }
        }
        .contentShape(Rectangle())
        .onLongPressGesture(minimumDuration: 0.55) {
            // Long-press enters selection once. From then on, a normal tap on
            // the task title adds or removes rows, so selecting a batch does
            // not require holding every single item.
            guard !isBulkSelecting else { return }
            bulkSelectionMode = true
            bulkSelection.insert(row.key)
        }
        .overlay {
            if bulkSelection.contains(row.key) {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    private func toggleBulkSelection(_ key: String) {
        guard isBulkSelecting else { return }
        if bulkSelection.contains(key) {
            bulkSelection.remove(key)
        } else {
            bulkSelection.insert(key)
        }
    }

    private func completeSelectedTodos() {
        let selected = orderedTodoRows.filter { bulkSelection.contains($0.key) }
        for row in selected {
            switch row.kind {
            case .plan(let occurrence):
                guard !isDone(occurrence) else { continue }
                PlanCompletionService.setDone(
                    true, for: occurrence.plan, on: occurrence.day,
                    completions: allCompletions, in: context
                )
            case .memo(let memo):
                if !memo.done { memo.setDone(true) }
            case .subscribed(let todo):
                if !todo.done {
                    todo.setDone(true)
                    NotionCalendarService.pushCompletion(for: todo, in: context)
                }
            }
        }
        try? context.save()
        bulkSelection.removeAll()
        bulkSelectionMode = false
        AppGroup.markDataChanged()
        WidgetRefresher.saveAndSyncWidgets(context)
    }

    private func checkbox(done: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(done ? color : Color(.systemGray3), lineWidth: 1.5)
                    .frame(width: 22, height: 22)
                if done {
                    Circle()
                        .fill(color)
                        .frame(width: 22, height: 22)
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    private func isDone(_ occurrence: DisplayedPlanOccurrence) -> Bool {
        PlanCompletionService.isDone(
            occurrence.plan,
            on: occurrence.day,
            completions: allCompletions
        )
    }

    private func planRow(_ plan: PlanEntry, occurrenceDay: Date, selectionKey: String) -> some View {
        let color = Color(hex: plan.category?.colorHex ?? "#8B8F97")
        let title = plan.todo.isEmpty ? "\(plan.category?.name ?? "未分类")（未填写待办）" : plan.todo
        let isExpanded = expandedPlanID == plan.id
        let isDone = PlanCompletionService.isDone(
            plan,
            on: occurrenceDay,
            completions: allCompletions
        )
        let duration = PlanDurationStats.summary(for: plan, entries: allEntries)

        let isPlanRunning = runningEntry?.linkedPlan?.id == plan.id

        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                checkbox(done: isDone, color: color) {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        PlanCompletionService.setDone(
                            !isDone,
                            for: plan,
                            on: occurrenceDay,
                            completions: allCompletions,
                            in: context
                        )
                    }
                }
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)

                    Text(occurrenceDay.formatted(date: .numeric, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Text("\(minuteToHHMM(plan.startMin))–\(minuteToHHMM(plan.endMin))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Text(title)
                        .font(.caption)
                        .strikethrough(isDone)
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .lineLimit(1)
                    if duration.totalMs > 0 {
                        Text(TimeFormatting.fmtDur(duration.totalMs))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(.systemGray6))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(isExpanded ? color : .clear, lineWidth: 1)
                )
                .gesture(
                    TapGesture(count: 2)
                        .exclusively(before: TapGesture(count: 1))
                        .onEnded { tap in
                            if isBulkSelecting {
                                toggleBulkSelection(selectionKey)
                                return
                            }
                            switch tap {
                            case .first:
                                expandedPlanID = plan.id
                                planNotesFocusRequests[plan.id, default: 0] += 1
                            case .second:
                                expandedPlanID = isExpanded ? nil : plan.id
                            }
                        }
                )

                // Quick Play/Stop Action Button
                if let category = plan.category {
                    Button {
                        if isPlanRunning {
                            // Stop current tracking and ask which category to start next
                            let didStop = TrackingService.stop(in: context)
                            if didStop {
                                WidgetRefresher.reloadGoalAndMedalWidgets()
                            }
                            showNextCategorySheet = true
                        } else {
                            let entry = TrackingService.start(
                                category: category,
                                in: context,
                                onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
                            )
                            // Link through PlanLinking so the todo's text lands
                            // in the block's notes, exactly as it does when the
                            // two are linked by hand.
                            PlanLinking.link(entry: entry, to: plan, in: context)
                            WidgetRefresher.saveAndSyncWidgets(context)
                            WidgetRefresher.refreshAll(context: context)
                        }
                    } label: {
                        Image(systemName: isPlanRunning ? "stop.circle.fill" : "play.circle.fill")
                            .font(.system(size: 24))
                            .foregroundStyle(isPlanRunning ? Color.red : Color.green)
                    }
                    .buttonStyle(.plain)
                }
            }

            if isExpanded {
                PlanEditorForm(
                    plan: plan,
                    displayDay: occurrenceDay,
                    notesFocusRequest: planNotesFocusRequests[plan.id, default: 0]
                ) {
                    expandedPlanID = nil
                    PlanDeletion.delete(plan, in: context)
                    WidgetRefresher.saveAndSyncWidgets(context)
                } onDeleteOccurrence: {
                    expandedPlanID = nil
                    PlanDeletion.deleteOccurrence(plan, on: occurrenceDay, in: context)
                    WidgetRefresher.saveAndSyncWidgets(context)
                }
                .padding(.leading, 30)
            }
        }
        .id("\(plan.id)-\(occurrenceDay.timeIntervalSinceReferenceDate)-\(isDone)-\(isExpanded)-\(isPlanRunning)")
    }

    private func completedHistoryGroup(_ plan: PlanEntry) -> some View {
        let dates = PlanCompletionService.completedDates(for: plan, completions: allCompletions)
        let color = Color(hex: plan.category?.colorHex ?? "#8B8F97")
        let expanded = Binding(
            get: { expandedCompletionGroups.contains(plan.id) },
            set: { value in
                if value { expandedCompletionGroups.insert(plan.id) }
                else { expandedCompletionGroups.remove(plan.id) }
            }
        )

        return DisclosureGroup(isExpanded: expanded) {
            VStack(spacing: 5) {
                ForEach(dates, id: \.self) { completedDay in
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(color)
                        Text(completedDay.formatted(date: .complete, time: .omitted))
                            .font(.caption)
                        Spacer()
                        Button("撤销") {
                            PlanCompletionService.setDone(
                                false,
                                for: plan,
                                on: completedDay,
                                completions: allCompletions,
                                in: context
                            )
                        }
                        .font(.caption2)
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding(.top, 6)
        } label: {
            HStack(spacing: 7) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(plan.todo.isEmpty ? (plan.category?.name ?? "未分类") : plan.todo)
                    .font(.caption.bold())
                    .lineLimit(1)
                Spacer()
                Text("已完成 \(dates.count) 次")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8))
    }

    private func memoRow(_ memo: Memo, selectionKey: String) -> some View {
        MemoRowItem(
            memo: memo,
            context: context,
            isBulkSelecting: isBulkSelecting,
            onSelect: { toggleBulkSelection(selectionKey) }
        ) { convertingMemo = $0 }
    }

    /// Read-only row for an event from a subscribed calendar: the text and
    /// time come from the feed, only the checkbox is ours.
    private func subscribedRow(_ todo: SubscribedTodo, selectionKey: String) -> some View {
        let isRunning = runningEntry?.linkedSubscribedTodoUID == todo.uid
        return HStack(spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    todo.setDone(!todo.done)
                    WidgetRefresher.saveAndSyncWidgets(context)
                    AppGroup.markDataChanged()
                    NotionCalendarService.pushCompletion(for: todo, in: context)
                }
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(todo.done ? Color(.systemGray) : Color(.systemGray3), lineWidth: 1.5)
                        .frame(width: 22, height: 22)
                    if todo.done {
                        Circle().fill(Color(.systemGray)).frame(width: 22, height: 22)
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)

            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 9))
                    .foregroundStyle(Color(hex: subscriptionColorHex(todo)))
                // In the "全部" scope rows from many days sit together, so the
                // time alone is ambiguous — show the date as well.
                Text(subscribedWhen(todo))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(todo.title.isEmpty ? "（无标题）" : todo.title)
                    .font(.caption)
                    .strikethrough(todo.done)
                    .foregroundStyle(todo.done ? .secondary : .primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(.systemGray6)))
            .contentShape(Rectangle())
            // The row body opens the event's own page; the feed owns the title
            // and time, so there is nothing to edit inline.
            .onTapGesture {
                if isBulkSelecting {
                    toggleBulkSelection(selectionKey)
                } else {
                    detailSubscribedTodo = todo
                }
            }

            // A plain toggle, not a menu: one tap flips the eye. A popup for a
            // single binary choice is one tap too many.
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    todo.showsInPlan.toggle()
                    WidgetRefresher.saveAndSyncWidgets(context)
                    AppGroup.markDataChanged()
                }
            } label: {
                Image(systemName: todo.showsInPlan ? "eye" : "eye.slash")
                    .font(.caption)
                    .foregroundStyle(todo.showsInPlan ? Color.secondary : Color.orange)
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(todo.showsInPlan ? "从计划与变化隐藏" : "显示在计划与变化")

            if let category = todo.category {
                Button {
                    if isRunning {
                        let didStop = TrackingService.stop(in: context)
                        if didStop {
                            WidgetRefresher.reloadGoalAndMedalWidgets()
                        }
                        showNextCategorySheet = true
                    } else {
                        let entry = TrackingService.start(
                            category: category,
                            in: context,
                            onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
                        )
                        entry.linkedSubscribedTodoUID = todo.uid
                        WidgetRefresher.saveAndSyncWidgets(context)
                        WidgetRefresher.refreshAll(context: context)
                    }
                } label: {
                    Image(systemName: isRunning ? "stop.circle.fill" : "play.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(isRunning ? Color.red : Color.green)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isRunning ? "停止记录" : "开始记录 \(category.name)")
            }
        }
        .opacity(todo.showsInPlan ? 1 : 0.72)
    }

    /// Each subscribed calendar can be given its own colour in Settings.
    private func subscriptionColorHex(_ todo: SubscribedTodo) -> String {
        allSubscriptions.first { $0.id == todo.subscriptionID }?.colorHex ?? "#5B7FBF"
    }

    /// Date only matters when rows from several days are on screen at once.
    private func subscribedWhen(_ todo: SubscribedTodo) -> String {
        let time = todo.isAllDay
            ? "全天"
            : String(format: "%02d:%02d", todo.startMin / 60, todo.startMin % 60)
        guard showAllTodos else { return time }
        return "\(todo.date.formatted(.dateTime.month(.defaultDigits).day())) \(time)"
    }
}

private struct MemoRowItem: View {
    @Bindable var memo: Memo
    let context: ModelContext
    let isBulkSelecting: Bool
    let onSelect: () -> Void
    let onConvert: (Memo) -> Void

    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost
    @State private var showDetails = false

    var body: some View {
        let isDone = memo.done
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        memo.setDone(!isDone)
                        WidgetRefresher.saveAndSyncWidgets(context)
                    }
                } label: {
                    ZStack {
                        Circle()
                            .strokeBorder(isDone ? Color(.systemGray) : Color(.systemGray3), lineWidth: 1.5)
                            .frame(width: 22, height: 22)
                        if isDone {
                            Circle().fill(Color(.systemGray)).frame(width: 22, height: 22)
                            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        }
                    }
                }
                .buttonStyle(.plain)

                HStack(spacing: 6) {
                    Circle().fill(Color(.systemGray3)).frame(width: 7, height: 7)

                    Text(memo.date.formatted(date: .numeric, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    Group {
                        Text(memo.text.isEmpty ? "双击添加备忘/待办…" : memo.text)
                            .font(.caption)
                            .strikethrough(isDone)
                            .foregroundStyle(memo.text.isEmpty || isDone ? .secondary : .primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) {
                                if isBulkSelecting { onSelect() }
                                else { startEditing() }
                            }
                            .onTapGesture {
                                if isBulkSelecting { onSelect() }
                            }
                    }

                    Button {
                        withAnimation(.easeInOut(duration: 0.15)) { showDetails.toggle() }
                    } label: {
                        Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(.systemGray6))
                )

                Button {
                    context.delete(memo)
                    WidgetRefresher.saveAndSyncWidgets(context)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            if showDetails {
                VStack(alignment: .leading, spacing: 6) {
                    DatePicker("日期", selection: $memo.date, displayedComponents: [.date])
                        .font(.caption)
                        .onChange(of: memo.date) { _, _ in WidgetRefresher.saveAndSyncWidgets(context) }
                    Button {
                        onConvert(memo)
                        showDetails = false
                    } label: {
                        Text("转成时间块")
                            .font(.caption.bold())
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9))
            }
        }
        // No per-row keyboard toolbar: every visible row registered one, so
        // four memos on screen stacked four "完成" buttons above the keyboard.
        // Return commits, and tapping anywhere off the field saves too.
        .id("\(memo.id)-\(isDone)")
    }

    private func startEditing() {
        noteEditCenter.open(NoteEditRequest(
            id: memo.id,
            subtitle: memo.date.formatted(date: .numeric, time: .omitted),
            placeholder: "备忘/待办…",
            initialText: memo.text,
            onCommit: { commitText($0) }
        ), host: noteEditHost)
    }

    private func commitText(_ text: String) {
        guard text != memo.text else { return }
        memo.text = text
        WidgetRefresher.saveAndSyncWidgets(context)
    }
}
