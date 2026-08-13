import SwiftUI
import SwiftData

/// Editor for a plan entry: time range, repeat rule (with per-type options), notes, delete.
/// Used both inline (todo list expansion) and inside a sheet (overlay block tap).
struct PlanEditorForm: View {
    @Bindable var plan: PlanEntry
    var displayDay: Date? = nil
    var notesFocusRequest: Int = 0
    var usesOverlayLayout = false
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \TimeEntry.startTs) private var allEntries: [TimeEntry]
    @Query private var allCompletions: [PlanCompletion]
    @Query private var allScheduleSegments: [PlanScheduleSegment]
    @Query private var allPlans: [PlanEntry]
    @Query private var allIrregularOccurrences: [IrregularOccurrence]
    let onDelete: () -> Void
    /// Deleting just this day's occurrence of a recurring todo. Nil where that
    /// distinction does not apply.
    var onDeleteOccurrence: (() -> Void)?

    @State private var draftTodo: String
    @State private var showTimeBlockPicker = false
    @State private var categoryPickerExpanded = false
    @State private var confirmingDelete = false
    /// The irregular series this todo is about to be folded into.
    @State private var pendingMerge: PlanEntry?
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost

    init(
        plan: PlanEntry,
        displayDay: Date? = nil,
        notesFocusRequest: Int = 0,
        usesOverlayLayout: Bool = false,
        onDelete: @escaping () -> Void,
        onDeleteOccurrence: (() -> Void)? = nil
    ) {
        self.plan = plan
        self.displayDay = displayDay
        self.notesFocusRequest = notesFocusRequest
        self.usesOverlayLayout = usesOverlayLayout
        self.onDelete = onDelete
        self.onDeleteOccurrence = onDeleteOccurrence
        self._draftTodo = State(initialValue: plan.todo)
    }

    private static let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]
    private static let nthOptions: [(Int, String)] = [(1, "第1个"), (2, "第2个"), (3, "第3个"), (4, "第4个"), (5, "第5个"), (-1, "最后一个")]

    private var repeatType: PlanRepeatType {
        PlanRepeatType(rawValue: plan.repeatType) ?? .none
    }

    private var referenceDay: Date {
        displayDay ?? plan.date
    }

    private var dayEntries: [TimeEntry] {
        PlanDurationStats.availableEntries(on: referenceDay, entries: allEntries)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button(action: toggleCompletion) {
                    Image(systemName: isDone ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(isDone ? Color.green : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isDone ? "标记为未完成" : "标记为完成")

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(referenceDay.formatted(date: .numeric, time: .omitted)) · \(plan.category?.name ?? "未分类")")
                        .font(.subheadline.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("预计: \(TimeFormatting.fmtDur(Double(plan.endMin - plan.startMin) * 60_000))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if durationSummary.totalMs > 0 {
                        Text(durationText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(role: .destructive) {
                    // Deleting a recurring todo also throws away every
                    // completion it ever recorded, so it always asks first.
                    if PlanCompletionService.isRecurring(plan) {
                        confirmingDelete = true
                    } else {
                        onDelete()
                    }
                } label: {
                    Image(systemName: "trash")
                        .font(.caption)
                }
            }

            DatePicker("计划日期", selection: planDateBinding, displayedComponents: [.date])
                .font(.caption)

            if usesOverlayLayout {
                todoEditor
                collapsibleCategoryEditor
            } else {
                categoryEditor
            }

            HStack {
                DatePicker("", selection: minuteBinding(\.startMin), displayedComponents: [.hourAndMinute])
                    .labelsHidden()
                Text("–").foregroundStyle(.secondary)
                DatePicker("", selection: minuteBinding(\.endMin), displayedComponents: [.hourAndMinute])
                    .labelsHidden()
                Spacer()
            }

            Text("重复").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Picker("重复", selection: Binding(
                    get: { repeatType },
                    set: { applyRepeatType($0); try? context.save() }
                )) {
                    ForEach(PlanRepeatType.allCases, id: \.self) { type in
                        Text(type.label).tag(type)
                    }
                }
                .pickerStyle(.menu)

                switch repeatType {
                case .everyN:
                    HStack(spacing: 6) {
                        Button { plan.everyN = max(1, plan.everyN - 1); try? context.save() } label: {
                            Image(systemName: "minus.circle")
                        }
                        Text("每 \(plan.everyN) 天").font(.caption)
                        Button { plan.everyN += 1; try? context.save() } label: {
                            Image(systemName: "plus.circle")
                        }
                    }
                    .buttonStyle(.plain)
                default:
                    EmptyView()
                }
            }

            switch repeatType {
            case .weekly:
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { index in
                        let isOn = plan.weekdayMask & (1 << index) != 0
                        Button {
                            plan.weekdayMask ^= (1 << index)
                            try? context.save()
                        } label: {
                            Text(Self.weekdayNames[index])
                                .font(.caption2)
                                .frame(width: 26, height: 26)
                                .background(isOn ? Color.accentColor : Color(.systemGray5))
                                .foregroundStyle(isOn ? .white : .primary)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .monthlyDate:
                Picker("日期", selection: Binding(
                    get: { plan.monthlyDay },
                    set: { plan.monthlyDay = $0; try? context.save() }
                )) {
                    ForEach(1...31, id: \.self) { d in Text("\(d)日").tag(d) }
                }
                .pickerStyle(.menu)
            case .monthlyWeekday:
                HStack(spacing: 8) {
                    Picker("第几个", selection: Binding(
                        get: { plan.monthlyNth },
                        set: { plan.monthlyNth = $0; try? context.save() }
                    )) {
                        ForEach(Self.nthOptions, id: \.0) { value, label in Text(label).tag(value) }
                    }
                    .pickerStyle(.menu)
                    Picker("周几", selection: Binding(
                        get: { plan.monthlyWeekday },
                        set: { plan.monthlyWeekday = $0; try? context.save() }
                    )) {
                        ForEach(1...7, id: \.self) { wd in Text("周\(Self.weekdayNames[wd - 1])").tag(wd) }
                    }
                    .pickerStyle(.menu)
                }
            default:
                EmptyView()
            }

            if !usesOverlayLayout {
                todoEditor
            }

            reminderSection

            // Only offered where there is room to read the explanation, and
            // only when this todo could actually join a series.
            if !usesOverlayLayout {
                mergeIntoIrregularSection
            }

            linkedTimeBlocksSection
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.systemGray6).opacity(0.6))
        )
        .confirmationDialog(
            "删除重复待办？",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            if onDeleteOccurrence != nil, PlanCompletionService.isRecurring(plan) {
                Button("仅删除 (referenceDay.formatted(date: .abbreviated, time: .omitted))", role: .destructive) {
                    onDeleteOccurrence?()
                }
                Button("删除全部重复", role: .destructive) { onDelete() }
            } else {
                Button("删除", role: .destructive) { onDelete() }
            }
            Button("取消", role: .cancel) { confirmingDelete = false }
        } message: {
            let completed = PlanCompletionService.completedDates(for: plan, completions: allCompletions).count
            let title = plan.todo.isEmpty ? (plan.category?.name ?? "未分类") : plan.todo
            if onDeleteOccurrence != nil, PlanCompletionService.isRecurring(plan) {
                Text("可仅删除 \(referenceDay.formatted(date: .abbreviated, time: .omitted)) 这一项，保留其余重复；或删除「\(title)」的整个系列\(completed > 0 ? "（含 \(completed) 次完成记录）" : "")。")
            } else {
                Text(completed > 0
                     ? "「\(title)」及其 \(completed) 次完成记录都会被删除。此操作无法撤销。"
                     : "「\(title)」会被删除。此操作无法撤销。")
            }
        }
        .onAppear {
            draftTodo = plan.todo
            if notesFocusRequest > 0 { startTodoEditing() }
        }
        .onChange(of: notesFocusRequest) {
            draftTodo = plan.todo
            startTodoEditing()
        }
        .onDisappear { commitTodo() }
    }

    private var durationSummary: PlanDurationSummary {
        PlanDurationStats.summary(for: plan, entries: allEntries)
    }

    private var todoEditor: some View {
        // Tapping opens the shared bottom panel, like every other notes field.
        Text(draftTodo.isEmpty ? "添加备注/待办事项…" : draftTodo)
            .font(.caption)
            .foregroundStyle(draftTodo.isEmpty ? .secondary : .primary)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(8)
            .background(Color(.systemGray6))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
            .onTapGesture { startTodoEditing() }
    }

    private func startTodoEditing() {
        noteEditCenter.open(NoteEditRequest(
            id: plan.id,
            subtitle: plan.category?.name ?? "未分类",
            placeholder: "添加备注/待办事项…",
            initialText: plan.todo,
            onCommit: { text in
                draftTodo = text
                commitTodo()
            }
        ), host: noteEditHost)
    }

    private var reminderSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("待办提醒", isOn: Binding(
                get: { plan.reminderEnabled },
                set: { enabled in
                    plan.reminderEnabled = enabled
                    try? context.save()
                    Task { @MainActor in
                        if enabled {
                            let granted = await PlanReminderService.requestAuthorizationAndSchedule(in: context)
                            if !granted {
                                plan.reminderEnabled = false
                                try? context.save()
                            }
                        } else {
                            await PlanReminderService.rescheduleIfAuthorized(in: context)
                        }
                    }
                }
            ))
            .font(.caption)

            if plan.reminderEnabled {
                Picker("提前", selection: Binding(
                    get: { plan.reminderMinutesBefore },
                    set: { minutes in
                        plan.reminderMinutesBefore = minutes
                        try? context.save()
                        Task { await PlanReminderService.rescheduleIfAuthorized(in: context) }
                    }
                )) {
                    Text("准时").tag(0)
                    Text("提前 5 分钟").tag(5)
                    Text("提前 10 分钟").tag(10)
                    Text("提前 15 分钟").tag(15)
                    Text("提前 30 分钟").tag(30)
                    Text("提前 1 小时").tag(60)
                }
                .pickerStyle(.menu)
                .font(.caption)
            }
        }
    }

    private var categorySelection: Binding<Category?> {
        Binding(
            get: { plan.category },
            set: { plan.category = $0 }
        )
    }

    private var categoryEditor: some View {
        CategoryChoicePicker(
            categories: categories,
            selection: categorySelection,
            onChange: { try? context.save() }
        )
    }

    private var collapsibleCategoryEditor: some View {
        DisclosureGroup(isExpanded: $categoryPickerExpanded) {
            CategoryChoicePicker(
                categories: categories,
                selection: categorySelection,
                onChange: {
                    try? context.save()
                    categoryPickerExpanded = false
                },
                showsTitle: false,
                collapsible: false
            )
            .padding(.top, 6)
        } label: {
            HStack(spacing: 8) {
                Text("分类")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if let category = plan.category {
                    Text(category.name)
                        .font(.caption2.bold())
                        .lineLimit(1)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color(hex: category.colorHex))
                        .clipShape(Capsule())
                } else {
                    Text("未分类")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .tint(.primary)
    }

    private var isDone: Bool {
        PlanCompletionService.isDone(
            plan,
            on: referenceDay,
            completions: allCompletions
        )
    }

    private func toggleCompletion() {
        PlanCompletionService.setDone(
            !isDone,
            for: plan,
            on: referenceDay,
            completions: allCompletions,
            in: context
        )
    }

    private var linkedEntries: [TimeEntry] {
        PlanDurationStats.linkedEntries(for: plan, entries: allEntries)
    }

    private var dayTotalMs: Double {
        PlanDurationStats.total(for: plan, entries: allEntries, on: referenceDay)
    }

    private var durationText: String {
        let type = PlanRepeatType(rawValue: plan.repeatType) ?? .none
        if type == .none {
            return "已做 \(TimeFormatting.fmtDur(durationSummary.totalMs))"
        }
        return "累计 \(TimeFormatting.fmtDur(durationSummary.totalMs)) · 日均 \(TimeFormatting.fmtDur(durationSummary.averageMs))"
    }

    /// Series this todo could be folded into: every irregular one except
    /// itself. Hidden entirely when the todo already *is* an irregular series,
    /// since merging a series into another would lose its own history.
    private var mergeCandidates: [PlanEntry] {
        IrregularPlanService.mergeCandidates(for: plan, in: allPlans)
            .filter { $0.category?.id == plan.category?.id }
    }

    @ViewBuilder
    private var mergeIntoIrregularSection: some View {
        if !mergeCandidates.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("并入不定期系列")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Menu {
                    ForEach(mergeCandidates) { series in
                        Button {
                            pendingMerge = series
                        } label: {
                            Text(mergeMenuLabel(series))
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.merge")
                        Text("选择一个不定期待办…")
                        Spacer()
                        Image(systemName: "chevron.down")
                    }
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color(.systemGray4))
                    )
                }

                Text("这条待办会并入所选系列：已记录的时间会转到系列名下，这条本身会被删除。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .confirmationDialog(
                "并入不定期系列？",
                isPresented: Binding(
                    get: { pendingMerge != nil },
                    set: { if !$0 { pendingMerge = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingMerge
            ) { series in
                Button("并入「\(seriesName(series))」") { performMerge(into: series) }
                Button("取消", role: .cancel) { pendingMerge = nil }
            } message: { series in
                let linked = PlanDurationStats.linkedEntries(for: plan, entries: allEntries).count
                Text(linked > 0
                     ? "\(linked) 条已记录的时间会转到「\(seriesName(series))」名下，这条待办本身会被删除。"
                     : "这条待办会被删除，\(referenceDay.formatted(date: .abbreviated, time: .omitted)) 会记为「\(seriesName(series))」的一次。")
            }
        }
    }

    private func seriesName(_ series: PlanEntry) -> String {
        series.todo.isEmpty ? (series.category?.name ?? "未分类") : series.todo
    }

    private func mergeMenuLabel(_ series: PlanEntry) -> String {
        let summary = PlanDurationStats.summary(for: series, entries: allEntries)
        guard summary.activeDayCount > 0 else { return seriesName(series) }
        return "\(seriesName(series))（共 \(summary.activeDayCount) 次 · 平均 \(TimeFormatting.fmtDur(summary.averageMs))）"
    }

    private func performMerge(into series: PlanEntry) {
        pendingMerge = nil
        IrregularPlanService.convert(
            plan,
            into: series,
            on: referenceDay,
            occurrences: allIrregularOccurrences,
            in: context
        )
        WidgetRefresher.saveAndSyncWidgets(context)
        // This form is now showing a deleted plan — get out before anything
        // reads it.
        onDelete()
    }

    private var linkedTimeBlocksSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("关联时间块")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    showTimeBlockPicker = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "plus.circle")
                        Text("关联时间块")
                    }
                    .font(.caption2)
                    .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showTimeBlockPicker, arrowEdge: .top) {
                    timeBlockPicker
                        .presentationCompactAdaptation(.popover)
                }
            }

            if linkedEntries.isEmpty {
                Text("还没有时间块关联到这个待办，点击右上角「+ 关联时间块」可选择关联")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    statPill("累计", TimeFormatting.fmtDur(durationSummary.totalMs))
                    statPill("当天", TimeFormatting.fmtDur(dayTotalMs))
                    statPill("日均", TimeFormatting.fmtDur(durationSummary.averageMs))
                }

                VStack(spacing: 6) {
                    ForEach(linkedEntries.prefix(6)) { entry in
                        linkedEntryRow(entry)
                    }
                    if linkedEntries.count > 6 {
                        Text("还有 \(linkedEntries.count - 6) 个更早的时间块")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .padding(.top, 2)
    }

    private var timeBlockPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("选择当日时间块")
                        .font(.headline)
                    Text(referenceDay.formatted(date: .complete, time: .omitted))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { showTimeBlockPicker = false }
                    .font(.caption.bold())
            }

            if dayEntries.isEmpty {
                Text("这一天暂无可关联的时间块")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(dayEntries) { entry in
                            let isLinked = entry.linkedPlan?.id == plan.id
                            Button {
                                entry.setLinkedPlan(isLinked ? nil : plan)
                                try? context.save()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isLinked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(isLinked ? Color.accentColor : .secondary)
                                    Circle()
                                        .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
                                        .frame(width: 8, height: 8)
                                    Text(timeEntryLabel(entry))
                                        .font(.caption)
                                        .foregroundStyle(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(8)
                                .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.visible)
                .frame(maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(width: 330, height: min(520, max(260, CGFloat(dayEntries.count * 58 + 120))))
    }

    private func timeEntryLabel(_ entry: TimeEntry) -> String {
        let timeStr = entry.startTs.formatted(date: .omitted, time: .shortened)
        let cat = entry.category?.name ?? "未分类"
        let notes = entry.notes.isEmpty ? "" : " (\(entry.notes))"
        return "[\(timeStr)] \(cat)\(notes)"
    }

    private func statPill(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(.systemGray5).opacity(0.7))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func linkedEntryRow(_ entry: TimeEntry) -> some View {
        let end = entry.endTs ?? .now
        let duration = max(0, end.timeIntervalSince(entry.startTs) * 1000)
        let title = entry.notes.isEmpty ? (entry.category?.name ?? "未分类") : entry.notes
        let categoryName = entry.category?.name ?? "未分类"
        let color = Color(hex: entry.category?.colorHex ?? "#8B8F97")

        return HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                Text("\(entry.startTs.formatted(date: .numeric, time: .shortened)) · \(categoryName) · \(TimeFormatting.fmtDur(duration))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                entry.setLinkedPlan(nil)
                try? context.save()
                WidgetRefresher.refreshAll(context: context)
            } label: {
                Image(systemName: "link.badge.plus")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color(.systemGray5).opacity(0.45))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func applyRepeatType(_ type: PlanRepeatType) {
        let day = Calendar.current.startOfDay(for: referenceDay)
        let wasIrregular = IrregularPlanService.isIrregular(plan)

        if wasIrregular, type != .irregular {
            IrregularPlanService.convertToScheduled(
                plan,
                repeatType: type,
                on: day,
                occurrences: allIrregularOccurrences,
                in: context
            )
        } else {
            plan.repeatType = type.rawValue
        }

        switch type {
        case .weekly:
            if plan.weekdayMask == 0 {
                plan.weekdayMask = 1 << (PlanRecurrence.mondayWeekday(day) - 1)
            }
        case .monthlyDate:
            plan.monthlyDay = Calendar.current.component(.day, from: day)
        case .monthlyWeekday:
            plan.monthlyWeekday = PlanRecurrence.mondayWeekday(day)
            plan.monthlyNth = PlanRecurrence.isLastWeekdayOfMonth(day)
                ? -1
                : PlanRecurrence.nthWeekdayOfMonth(day)
        case .irregular:
            // An irregular todo is shown only on days it was recorded on, so
            // switching to it with no occurrences would make the todo vanish
            // from every day at once. Keep it on the day being edited.
            IrregularPlanService.adopt(
                series: plan,
                on: day,
                startMin: plan.startMin,
                endMin: plan.endMin,
                occurrences: allIrregularOccurrences,
                in: context
            )
        default:
            break
        }
    }

    private func commitTodo() {
        guard draftTodo != plan.todo else { return }
        plan.todo = draftTodo
        try? context.save()
    }

    private var planDateBinding: Binding<Date> {
        Binding(
            get: { plan.date },
            set: { newDate in
                plan.date = Calendar.current.startOfDay(for: newDate)
                try? context.save()
            }
        )
    }

    /// Times shown and edited here are the ones in force on `referenceDay`, so
    /// editing a recurring todo shifts it from that day forward rather than
    /// retroactively moving occurrences that already happened.
    private var effectiveTimes: (startMin: Int, endMin: Int) {
        IrregularPlanService.times(for: plan, on: referenceDay, occurrences: allIrregularOccurrences)
            ?? PlanSchedule.times(for: plan, on: referenceDay, segments: allScheduleSegments)
    }

    private func minuteBinding(_ keyPath: ReferenceWritableKeyPath<PlanEntry, Int>) -> Binding<Date> {
        let isStart = keyPath == \PlanEntry.startMin
        return Binding(
            get: {
                let times = effectiveTimes
                return Calendar.current.startOfDay(for: referenceDay)
                    .addingTimeInterval(Double(isStart ? times.startMin : times.endMin) * 60)
            },
            set: { newDate in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                let minute = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                let times = effectiveTimes
                let start = isStart ? minute : times.startMin
                let end = isStart ? times.endMin : minute
                if IrregularPlanService.isIrregular(plan) {
                    IrregularPlanService.moveOccurrence(
                        of: plan, on: referenceDay, startMin: start, endMin: end,
                        occurrences: allIrregularOccurrences, in: context
                    )
                } else {
                    PlanSchedule.move(
                        plan, on: referenceDay, startMin: start, endMin: end,
                        segments: allScheduleSegments, in: context
                    )
                }
                WidgetRefresher.saveAndSyncWidgets(context)
            }
        )
    }
}
