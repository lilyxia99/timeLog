import SwiftUI
import SwiftData

private enum OverlaySide {
    case plan, actual
}

private enum PlanOverlayInteractionMode: CaseIterable {
    case viewMove, complete, link, record

    var symbol: String {
        switch self {
        case .viewMove: return "👀👋"
        case .complete: return "✅"
        case .link: return "🔗"
        case .record: return "📝"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .viewMove: return "查看和移动"
        case .complete: return "快速完成待办"
        case .link: return "关联计划与实际时间"
        case .record: return "记录"
        }
    }
}

private enum PendingKind {
    case plan(startMin: Int, endMin: Int)
    case actual(startTs: Date, endTs: Date)
    /// An existing plan block dragged onto other plan blocks.
    case planMove(planID: UUID, startMin: Int, endMin: Int)
}

private struct PendingOverwrite: Identifiable {
    let id = UUID()
    let category: Category
    let kind: PendingKind
    let rangeText: String
    let itemDescriptions: [String]
}

/// Confirmation payload for linking a memo onto a time block that already has a
/// linked todo (plan or memo) — the user must approve overwriting it.
private struct MemoLinkConfirm: Identifiable {
    let id = UUID()
    let memo: Memo
    let entry: TimeEntry
}

/// In-flight long-press drag of a todo from the floating memo menu onto a
/// track. `location` is in the overlay's named coordinate space.
private struct MemoDragState {
    let memoID: UUID
    let text: String
    var location: CGPoint
    /// Nil until the finger is over a track, so the chip can follow the finger
    /// outside the grid without implying a drop target.
    var target: MemoDropTarget?
}

private struct MemoDropTarget: Equatable {
    let isPlanSide: Bool
    let startMin: Int
    let endMin: Int
    /// True when the drop would take over an existing block rather than
    /// creating a new one.
    let ontoExistingBlock: Bool
}

/// Left half = plan track, right half = actual (timeline) track, hour labels between.
/// Both tracks lay hours out vertically and minutes horizontally, and all 24 hours
/// fit on screen without scrolling. Long-press-drag a block to move it, drag its
/// left/right edge to change start/end — a move/resize that would overlap a
/// sibling in the same track freezes in place. Creating a new block over an
/// existing one prompts to overwrite it, fill only the gaps, or cancel.
struct PlanOverlayView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @Query private var allPlans: [PlanEntry]
    @Query private var allCompletions: [PlanCompletion]
    @Query private var allMemos: [Memo]
    @Query private var allSubscribedTodos: [SubscribedTodo]
    @Query private var allSubscriptions: [CalendarSubscription]
    @Query private var allScheduleSegments: [PlanScheduleSegment]
    @Query private var allIrregularOccurrences: [IrregularOccurrence]
    @Query private var allSkippedOccurrences: [PlanSkippedOccurrence]

    @AppStorage("timelineGranularity") private var granularity: Int = 15
    @AppStorage("memoAutoSort") private var memoAutoSort = true
    @AppStorage("memoAutoHideDone") private var memoAutoHideDone = false
    @State private var mode: PlanOverlayInteractionMode = .record
    @State private var selection: (side: OverlaySide, startMin: Int, endMin: Int)?
    @State private var dragAnchor: (side: OverlaySide, minute: Int)?
    @State private var selectedEntryID: UUID?
    @State private var selectedPlanID: UUID?
    @State private var linkingEntryID: UUID?
    @State private var linkingPlanID: UUID?
    @State private var linkConfirmation: String?
    @State private var pendingOverwrite: PendingOverwrite?
    @State private var memoMenuOpen = false
    @State private var memoDrag: MemoDragState?
    @State private var memoPressStart: Date?
    @State private var linkingMemoID: UUID?
    @State private var pendingMemoAction: MemoLinkConfirm?
    @State private var popoverHeight: CGFloat = 0
    @State private var nowTick = Date()
    /// Double-tapping a plan block edits its todo right on the block.
    /// Double-tapping a plan block edits its todo in the shared bottom panel.
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost
    /// Read-only page for a subscribed event's location / link / description.
    @State private var detailSubscribedTodo: SubscribedTodo?
    /// Visible subscribed events can be adjusted only through this lightweight
    /// menu; their feed-owned title and time are never editable here.
    @State private var selectedSubscribedTodoID: UUID?

    private let labelWidth: CGFloat = 22
    private let spaceName = "planOverlay"
    /// How long a memo row must be held before the touch becomes a drag.
    private let memoHoldToDrag: TimeInterval = 0.25

    private var isToday: Bool {
        Calendar.current.isDateInToday(day)
    }

    private func nowMinuteOfDay(at date: Date = .now) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private var dayEntries: [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }

    private var dayPlans: [PlanEntry] {
        PlanDayList.plans(
            on: day,
            plans: allPlans,
            skipped: allSkippedOccurrences,
            irregular: allIrregularOccurrences
        )
    }

    private var dayMemos: [Memo] {
        let dayStart = Calendar.current.startOfDay(for: day)
        let visible = allMemos
            .filter { Calendar.current.isDate($0.date, inSameDayAs: dayStart) }
            .filter { memoAutoHideDone ? !$0.done : true }
        if memoAutoSort {
            return visible.sorted { lhs, rhs in
                if lhs.done != rhs.done { return !lhs.done }
                return lhs.text < rhs.text
            }
        }
        return visible
    }

    private func planBlocks() -> [GridBlock] {
        let plans = dayPlans.map { plan in
            let isDone = PlanCompletionService.isDone(
                plan,
                on: day,
                completions: allCompletions
            )
            // A recurring plan may have been moved at some point; each day
            // shows the timing that was in force on that day.
            // An irregular series instead carries its times on the occurrence.
            let times = IrregularPlanService.times(
                for: plan, on: day, occurrences: allIrregularOccurrences
            ) ?? PlanSchedule.times(for: plan, on: day, segments: allScheduleSegments)
            return GridBlock(
                id: plan.id,
                startMin: times.startMin,
                endMin: times.endMin,
                color: Color(hex: plan.category?.colorHex ?? "#8B8F97"),
                textColor: Color(hex: plan.category?.textColorHex ?? "#FFFFFF"),
                name: planBlockTitle(plan),
                dimmed: isDone,
                completionMarked: isDone,
                draggable: mode == .viewMove,
                highlighted: mode == .link && linkingPlanID == plan.id
            )
        }

        // Subscribed calendar events sit on the plan track too — they are, after
        // all, planned time. Notion dates are writable, so those events behave
        // like normal plan blocks in the view/move mode. Other feeds remain
        // read-only because their next refresh would undo a local drag.
        //
        // They are returned *first* so they land underneath: blocks are drawn
        // in order and the topmost one takes the touch, so an event overlapping
        // a plan block used to swallow that block's drag entirely.
        let subscribed = timedSubscribedTodos.map { todo in
            GridBlock(
                id: todo.id,
                startMin: todo.startMin,
                endMin: todo.endMin,
                color: Color(hex: subscriptionColorHex(todo)),
                name: BlockLabel.title(detail: todo.title, category: "日历"),
                dimmed: todo.done,
                completionMarked: todo.done,
                draggable: mode == .viewMove && isNotion(todo)
            )
        }
        return subscribed + plans
    }

    /// Subscribed events that actually occupy a time range. All-day events are
    /// left out on purpose: spanning 00:00–24:00 they would blanket the whole
    /// plan column and hide everything else. They still appear in the todo list.
    private var planSubscribedTodos: [SubscribedTodo] {
        allSubscribedTodos.filter {
            $0.showsInPlan && Calendar.current.isDate($0.date, inSameDayAs: day)
        }
    }

    private var timedSubscribedTodos: [SubscribedTodo] {
        planSubscribedTodos.filter { !$0.isAllDay }
    }

    /// A date-only Notion property has no truthful hour to draw in the grid.
    /// Keep it visible as an all-day ribbon rather than inventing a time or
    /// covering the plan column from midnight to midnight.
    private var allDaySubscribedTodos: [SubscribedTodo] {
        planSubscribedTodos.filter(\.isAllDay)
    }

    private static let subscribedColorHex = "#5B7FBF"

    /// Each subscribed calendar can be given its own colour in Settings.
    private func subscriptionColorHex(_ todo: SubscribedTodo) -> String {
        allSubscriptions.first { $0.id == todo.subscriptionID }?.colorHex
            ?? Self.subscribedColorHex
    }

    private func isNotion(_ todo: SubscribedTodo) -> Bool {
        allSubscriptions.first { $0.id == todo.subscriptionID }?.source == NotionCalendarService.source
    }

    private func planBlockTitle(_ plan: PlanEntry) -> String {
        let title = BlockLabel.title(detail: plan.todo, category: plan.category?.name ?? "未分类")
        return title.isEmpty ? "未分类" : title
    }

    private func actualBlocks() -> [GridBlock] {
        let dayStart = Calendar.current.startOfDay(for: day)
        return dayEntries.map { entry in
            GridBlock(
                id: entry.id,
                startMin: max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60)),
                endMin: min(1440, Int(((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60).rounded())),
                color: Color(hex: entry.category?.colorHex ?? "#8B8F97"),
                textColor: Color(hex: entry.category?.textColorHex ?? "#FFFFFF"),
                name: BlockLabel.title(detail: entry.notes, category: entry.category?.name),
                linkedTodoCount: entry.linkedMemos.count,
                draggable: mode == .viewMove && !entry.isRunning,
                highlighted: mode == .link && linkingEntryID == entry.id
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let paletteWidth: CGFloat = 66
                let spacing: CGFloat = 6
                let headerHeight: CGFloat = 12
                let midnightLabelHeight: CGFloat = 12
                let modeTabsHeight: CGFloat = 113
                let paletteToModeSpacing: CGFloat = 4
                let paletteHeight = max(0, geo.size.height - modeTabsHeight - paletteToModeSpacing)
                let bodyWidth = max(0, geo.size.width - paletteWidth - spacing - 16)
                let trackWidth = max(1, (bodyWidth - labelWidth) / 2)
                let hourHeight = max(6, (geo.size.height - headerHeight - midnightLabelHeight) / 24)

                HStack(alignment: .top, spacing: spacing) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            Text("计划").font(.system(size: 9)).foregroundStyle(.secondary).frame(width: trackWidth)
                            Color.clear.frame(width: labelWidth, height: 1)
                            Text("实际").font(.system(size: 9)).foregroundStyle(.secondary).frame(width: trackWidth)
                        }
                        .frame(height: headerHeight)

                        overlayBody(trackWidth: trackWidth, hourHeight: hourHeight)
                    }
                    .frame(width: bodyWidth)

                    VStack(spacing: paletteToModeSpacing) {
                        paletteColumn(availableHeight: paletteHeight)
                            .frame(height: paletteHeight)
                        modeTabs
                            .frame(height: modeTabsHeight)
                    }
                    .frame(width: paletteWidth)
                    .frame(height: geo.size.height, alignment: .top)
                    .overlay {
                        if selectedPlanID != nil || selectedEntryID != nil {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture(perform: dismissDetail)
                                .zIndex(40)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }

        }
        .padding(.bottom, 10)
        .onChange(of: day) {
            selection = nil
            selectedEntryID = nil
            selectedPlanID = nil
            clearLinkSelection()
        }
        .onChange(of: mode) {
            selection = nil
            selectedEntryID = nil
            selectedPlanID = nil
            clearLinkSelection()
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { tick in
            if isToday { nowTick = tick }
        }
        .confirmationDialog(
            "关联待办到时间块",
            isPresented: Binding(
                get: { pendingMemoAction != nil },
                set: { if !$0 { pendingMemoAction = nil; linkingMemoID = nil; linkingEntryID = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("转化为待办时间块并覆盖") {
                if let action = pendingMemoAction {
                    MemoLinking.convertAndOverwrite(entry: action.entry, with: action.memo, in: context)
                    AppGroup.markDataChanged()
                    linkConfirmation = "已转化为时间块：\(action.memo.text.isEmpty ? "（空白）" : action.memo.text)"
                }
                pendingMemoAction = nil
                linkingMemoID = nil
                linkingEntryID = nil
            }
            Button("仅链接普通待办") {
                if let action = pendingMemoAction {
                    MemoLinking.link(entry: action.entry, to: action.memo, in: context)
                    AppGroup.markDataChanged()
                    linkConfirmation = "已关联待办：\(action.memo.text.isEmpty ? "（空白）" : action.memo.text)"
                }
                pendingMemoAction = nil
                linkingMemoID = nil
                linkingEntryID = nil
            }
            Button("取消", role: .cancel) {
                pendingMemoAction = nil
                linkingMemoID = nil
                linkingEntryID = nil
            }
        }
        .sheet(item: $pendingOverwrite) { pending in
            ConfirmOverwriteSheet(
                categoryName: pending.category.name,
                rangeText: pending.rangeText,
                itemDescriptions: pending.itemDescriptions,
                onCancel: { pendingOverwrite = nil; selection = nil },
                onOverwrite: {
                    switch pending.kind {
                    case .plan(let s, let e):
                        PlanAssignment.commit(category: pending.category, day: day, startMin: s, endMin: e, in: context)
                    case .actual(let s, let e):
                        LogAssignment.commit(category: pending.category, startTs: s, endTs: e, in: context)
                    case .planMove(let id, let s, let e):
                        PlanAssignment.move(planID: id, day: day, startMin: s, endMin: e, in: context)
                    }
                    pendingOverwrite = nil
                    selection = nil
                },
                onFillGapsOnly: {
                    switch pending.kind {
                    case .plan(let s, let e):
                        PlanAssignment.commitOnlyGaps(category: pending.category, day: day, startMin: s, endMin: e, in: context)
                    case .actual(let s, let e):
                        LogAssignment.commitOnlyGaps(category: pending.category, startTs: s, endTs: e, in: context)
                    case .planMove(let id, let s, let e):
                        PlanAssignment.moveIntoGapsOnly(planID: id, day: day, startMin: s, endMin: e, in: context)
                    }
                    pendingOverwrite = nil
                    selection = nil
                }
            )
        }
        // Must be a sibling of the overwrite sheet, not nested inside its
        // content: attached there it could only ever present while the
        // confirmation dialog was already on screen, so tapping an actual
        // block set selectedEntryID and nothing appeared.
        .confirmationDialog(
            "订阅日历事件",
            isPresented: Binding(
                get: { selectedSubscribedTodoID != nil },
                set: { if !$0 { selectedSubscribedTodoID = nil } }
            )
        ) {
            if let id = selectedSubscribedTodoID,
               let todo = allSubscribedTodos.first(where: { $0.id == id }) {
                Button(todo.showsInPlan ? "从计划与变化隐藏" : "显示在计划与变化") {
                    todo.showsInPlan.toggle()
                    WidgetRefresher.saveAndSyncWidgets(context)
                    AppGroup.markDataChanged()
                    selectedSubscribedTodoID = nil
                }
                Button(todo.done ? "标记为未完成" : "标记为完成") {
                    todo.setDone(!todo.done)
                    WidgetRefresher.saveAndSyncWidgets(context)
                    AppGroup.markDataChanged()
                    NotionCalendarService.pushCompletion(for: todo, in: context)
                    selectedSubscribedTodoID = nil
                }
                Button("查看详情") {
                    selectedSubscribedTodoID = nil
                    detailSubscribedTodo = todo
                }
                Button("取消", role: .cancel) { selectedSubscribedTodoID = nil }
            }
        } message: {
            if let id = selectedSubscribedTodoID,
               let todo = allSubscribedTodos.first(where: { $0.id == id }) {
                Text(todo.title)
            }
        }
        .sheet(item: $detailSubscribedTodo) { todo in
            SubscribedTodoDetailView(todo: todo)
        }
        .sheet(isPresented: Binding(
            get: { selectedEntryID != nil },
            set: { if !$0 { selectedEntryID = nil } }
        )) {
            // Looked up in the unfiltered list on purpose: editing the date
            // moves the block off this day, and resolving against `dayEntries`
            // would leave the sheet mounted with nothing to show — a white
            // screen — until it was dismissed by hand.
            if let entry = allEntries.first(where: { $0.id == selectedEntryID }) {
                // Scrollable: a long note used to push the rest of the card
                // past the bottom of a half sheet with no way to reach it.
                ScrollView {
                    NoteEditHost {
                        EntryEditorCard(entry: entry) {
                            selectedEntryID = nil
                        }
                        .padding(.bottom, 12)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        // Plan detail matches the actual-block detail: a half sheet that slides
        // up, and tapping outside it drops it back down.
        .sheet(isPresented: Binding(
            get: { selectedPlanID != nil },
            set: { if !$0 { selectedPlanID = nil } }
        )) {
            // Unfiltered for the same reason as the entry sheet above: changing
            // the plan's date drops it out of `dayPlans` mid-edit.
            if let plan = allPlans.first(where: { $0.id == selectedPlanID }) {
                ScrollView {
                    NoteEditHost {
                    PlanEditorForm(plan: plan, displayDay: day, usesOverlayLayout: false) {
                        PlanDeletion.delete(plan, in: context)
                        WidgetRefresher.saveAndSyncWidgets(context)
                        selectedPlanID = nil
                    } onDeleteOccurrence: {
                        PlanDeletion.deleteOccurrence(plan, on: day, in: context)
                        WidgetRefresher.saveAndSyncWidgets(context)
                        selectedPlanID = nil
                    }
                    .padding()
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: - Body

    private func overlayBody(trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    HStack(spacing: 0) {
                        Rectangle().fill(Color(.systemGray6)).frame(width: trackWidth)
                        Text("\(hour)")
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth)
                        Rectangle().fill(Color(.systemGray6)).frame(width: trackWidth)
                    }
                    .frame(height: hourHeight)
                    .overlay(Divider(), alignment: .bottom)
                }
            }
            .contentShape(Rectangle())
            .gesture(selectGesture(trackWidth: trackWidth, hourHeight: hourHeight))

            HStack(spacing: 0) {
                Divider().frame(width: trackWidth)
                Text("24")
                    .font(.system(size: 8))
                    .foregroundStyle(.secondary)
                    .frame(width: labelWidth)
                Divider().frame(width: trackWidth)
            }
            .frame(height: 12)
            .offset(y: hourHeight * 24)
            .allowsHitTesting(false)

            BlockTrack(
                blocks: planBlocks(),
                hourHeight: hourHeight,
                trackWidth: trackWidth,
                baseX: 0,
                granularity: granularity,
                spaceName: spaceName,
                blocksInteractive: mode != .record,
                allowsOverlap: true,
                minuteAt: { point in hit(at: point, trackWidth: trackWidth, hourHeight: hourHeight).minute },
                onTap: { id in
                    selection = nil
                    selectedEntryID = nil
                    // A subscribed event is read-only apart from its checkbox,
                    // so it only reacts in complete mode.
                    if let todo = timedSubscribedTodos.first(where: { $0.id == id }) {
                        if mode == .complete {
                            // ✅ is intentionally immediate: this matches the
                            // app-owned plan blocks and makes subscribed events
                            // practical to check off from the grid.
                            todo.setDone(!todo.done)
                            WidgetRefresher.saveAndSyncWidgets(context)
                            AppGroup.markDataChanged()
                            NotionCalendarService.pushCompletion(for: todo, in: context)
                        } else {
                            selectedSubscribedTodoID = id
                        }
                        selectedPlanID = nil
                        return
                    }
                    if mode == .link {
                        selectPlanForLink(id)
                        selectedPlanID = nil
                    } else if mode == .complete,
                       let plan = dayPlans.first(where: { $0.id == id }) {
                        toggleCompletion(of: plan)
                        selectedPlanID = nil
                    } else {
                        selectedPlanID = selectedPlanID == id ? nil : id
                    }
                },
                onDoubleTap: { id in
                    guard let plan = dayPlans.first(where: { $0.id == id }) else { return }
                    selectedPlanID = nil
                    selectedEntryID = nil
                    noteEditCenter.open(NoteEditRequest(
                        id: id,
                        subtitle: "\(minuteToHHMM(plan.startMin))–\(minuteToHHMM(plan.endMin)) · \(plan.category?.name ?? "未分类")",
                        placeholder: "待办…",
                        initialText: plan.todo,
                        onCommit: { commitTodo(planID: id, text: $0) }
                    ), host: noteEditHost)
                },
                onCommit: { id, startMin, endMin in
                    if let todo = timedSubscribedTodos.first(where: { $0.id == id }), isNotion(todo) {
                        // Dragging a Notion item can move it and resize it just
                        // like a local plan. The PATCH runs separately so the
                        // block settles immediately under the user's finger.
                        let dayStart = Calendar.current.startOfDay(for: day)
                        todo.date = dayStart
                        todo.dayKey = PlanCompletion.dayKey(for: dayStart)
                        todo.startMin = startMin
                        todo.endMin = endMin
                        todo.isAllDay = false
                        try? context.save()
                        WidgetRefresher.saveAndSyncWidgets(context)
                        NotionCalendarService.pushDate(for: todo, in: context)
                        return
                    }
                    guard let plan = dayPlans.first(where: { $0.id == id }) else { return }
                    // Judged by where each plan sits *today*: a moved recurring
                    // plan still stores its original times, so comparing those
                    // reported collisions with blank space.
                    let clashes = dayPlans.filter { other in
                        guard other.id != id else { return false }
                        let times = IrregularPlanService.times(
                            for: other, on: day, occurrences: allIrregularOccurrences
                        ) ?? PlanSchedule.times(for: other, on: day, segments: allScheduleSegments)
                        return IntervalMath.overlaps((times.startMin, times.endMin), (startMin, endMin))
                    }
                    guard !clashes.isEmpty else {
                        // Recurring plans move from this day forward only, so
                        // occurrences already past — and any completed ones —
                        // keep the time they actually happened at.
                        if IrregularPlanService.isIrregular(plan) {
                            IrregularPlanService.moveOccurrence(
                                of: plan, on: day, startMin: startMin, endMin: endMin,
                                occurrences: allIrregularOccurrences, in: context
                            )
                        } else {
                            PlanSchedule.move(
                                plan, on: day, startMin: startMin, endMin: endMin,
                                segments: allScheduleSegments, in: context
                            )
                        }
                        WidgetRefresher.saveAndSyncWidgets(context)
                        return
                    }
                    // Landing on other plans asks the same question a fresh
                    // drag-select does, rather than silently clobbering them.
                    pendingOverwrite = PendingOverwrite(
                        category: plan.category ?? categories.first ?? Category(name: "", colorHex: "#8B8F97", sortOrder: 0),
                        kind: .planMove(planID: id, startMin: startMin, endMin: endMin),
                        rangeText: "\(minuteToHHMM(startMin)) – \(minuteToHHMM(endMin))",
                        itemDescriptions: clashes.map {
                            "\(planBlockTitle($0)) \(minuteToHHMM($0.startMin))–\(minuteToHHMM($0.endMin))"
                        }
                    )
                }
            )

            if !allDaySubscribedTodos.isEmpty {
                allDaySubscriptionRibbon(trackWidth: trackWidth)
                    .offset(x: 2, y: 2)
                    .zIndex(12)
            }

            BlockTrack(
                blocks: actualBlocks(),
                hourHeight: hourHeight,
                trackWidth: trackWidth,
                baseX: trackWidth + labelWidth,
                granularity: granularity,
                spaceName: spaceName,
                blocksInteractive: mode == .viewMove || mode == .link,
                minuteAt: { point in hit(at: point, trackWidth: trackWidth, hourHeight: hourHeight).minute },
                onTap: { id in
                    selection = nil
                    selectedPlanID = nil
                    if mode == .link {
                        selectEntryForLink(id)
                        selectedEntryID = nil
                    } else {
                        // Opening only, never toggling: a second tap that came
                        // too slowly to register as a double tap used to close
                        // the panel again, which read as "it opened and
                        // immediately went away". Dismissal is the sheet's job.
                        selectedEntryID = id
                    }
                },
                onDoubleTap: { id in
                    guard mode != .link else { return }
                    guard let entry = dayEntries.first(where: { $0.id == id }) else { return }
                    selection = nil
                    selectedPlanID = nil
                    // The actual-block counterpart to a double-tapped plan:
                    // skip the detail card and open its note editor directly.
                    // BlockTrack postpones its single tap when this handler is
                    // present, so no detail card is presented underneath.
                    selectedEntryID = nil
                    noteEditCenter.open(NoteEditRequest(
                        id: entry.id,
                        subtitle: "\(entry.startTs.formatted(.dateTime.hour().minute())) · \(entry.category?.name ?? "未分类")",
                        initialText: entry.notes,
                        onCommit: { text in
                            guard entry.notes != text else { return }
                            entry.notes = text
                            try? context.save()
                            WidgetRefresher.refreshAll(context: context)
                        }
                    ), host: noteEditHost)
                },
                onCommit: { id, startMin, endMin in
                    guard let entry = dayEntries.first(where: { $0.id == id }) else { return }
                    let dayStart = Calendar.current.startOfDay(for: day)
                    let clampedEnd = isToday ? min(endMin, nowMinuteOfDay()) : endMin
                    guard clampedEnd > startMin else { return }
                    entry.startTs = dayStart.addingTimeInterval(Double(startMin) * 60)
                    entry.endTs = dayStart.addingTimeInterval(Double(clampedEnd) * 60)
                    try? context.save()
                }
            )

            if isToday {
                nowIndicator(trackWidth: trackWidth, hourHeight: hourHeight, date: nowTick)
                    .allowsHitTesting(false)
                    .zIndex(15)
            }

            if let sel = selection {
                selectionOverlay(sel, trackWidth: trackWidth, hourHeight: hourHeight)
            }

            if mode == .link {
                linkModeStatus(trackWidth: trackWidth)
                    .zIndex(18)
            }

            if selectedPlanID != nil || selectedEntryID != nil {
                Color.clear
                    .contentShape(Rectangle())
                    .frame(width: trackWidth * 2 + labelWidth, height: hourHeight * 24)
                    .onTapGesture {
                        dismissDetail()
                    }
                    .zIndex(20)
            }

            floatingMemoMenu(trackWidth: trackWidth, hourHeight: hourHeight)
                .zIndex(25)

            memoDragOverlay(trackWidth: trackWidth, hourHeight: hourHeight)

        }
        .frame(height: hourHeight * 24 + 12)
        .coordinateSpace(name: spaceName)
        // Record mode draws a new block by dragging down a track. Simultaneous
        // so the blocks' own taps still get through.
        .simultaneousGesture(recordSelectionGesture(trackWidth: trackWidth, hourHeight: hourHeight))
    }

    private func allDaySubscriptionRibbon(trackWidth: CGFloat) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(allDaySubscribedTodos) { todo in
                    Button {
                        selection = nil
                        if mode == .complete {
                            todo.setDone(!todo.done)
                            WidgetRefresher.saveAndSyncWidgets(context)
                            AppGroup.markDataChanged()
                            NotionCalendarService.pushCompletion(for: todo, in: context)
                        } else {
                            selectedSubscribedTodoID = todo.id
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("全天")
                                .font(.system(size: 7, weight: .bold))
                            Text(todo.title)
                                .font(.system(size: 8, weight: .semibold))
                                .lineLimit(1)
                            if todo.done { Image(systemName: "checkmark").font(.system(size: 7, weight: .bold)) }
                        }
                        .padding(.horizontal, 5)
                        .frame(height: 18)
                        .background(Color(hex: subscriptionColorHex(todo)).opacity(todo.done ? 0.35 : 0.88), in: Capsule())
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
        .frame(width: max(0, trackWidth - 4), height: 20, alignment: .leading)
    }

    private func planPopover(_ plan: PlanEntry, trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        let popoverWidth = min(CGFloat(300), max(CGFloat(230), trackWidth * 1.7))
        let x = min(trackWidth * 2 + labelWidth - popoverWidth, max(0, CGFloat(plan.startMin % 60) / 60 * trackWidth))
        let blockY = CGFloat(plan.startMin / 60) * hourHeight
        let y = popoverY(blockY: blockY, hourHeight: hourHeight)

        return PlanEditorForm(plan: plan, displayDay: day, usesOverlayLayout: true) {
            PlanDeletion.delete(plan, in: context)
            WidgetRefresher.saveAndSyncWidgets(context)
            selectedPlanID = nil
        } onDeleteOccurrence: {
            PlanDeletion.deleteOccurrence(plan, on: day, in: context)
            WidgetRefresher.saveAndSyncWidgets(context)
            selectedPlanID = nil
        }
        .frame(width: popoverWidth)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        .measuredHeight(into: $popoverHeight)
        .offset(x: x, y: y)
        .zIndex(30)
    }

    private func commitTodo(planID: UUID, text: String) {
        guard let plan = allPlans.first(where: { $0.id == planID }), plan.todo != text else { return }
        plan.todo = text
        try? context.save()
        AppGroup.markDataChanged()
    }

    private func popoverY(blockY: CGFloat, hourHeight: CGFloat) -> CGFloat {
        PopoverPlacement.y(
            blockY: blockY,
            hourHeight: hourHeight,
            cardHeight: popoverHeight,
            gridHeight: hourHeight * 24
        )
    }

    private func dismissDetail() {
        selectedPlanID = nil
        selectedEntryID = nil
        selection = nil
    }

    private func clearLinkSelection() {
        linkingPlanID = nil
        linkingEntryID = nil
        linkConfirmation = nil
    }

    private func selectPlanForLink(_ id: UUID) {
        linkingPlanID = id
        linkConfirmation = nil
        completeLinkIfPossible()
    }

    private func selectEntryForLink(_ id: UUID) {
        linkingEntryID = id
        linkConfirmation = nil
        completeLinkIfPossible()
        linkMemoIfPossible()
    }

    private func completeLinkIfPossible() {
        guard
            let planID = linkingPlanID,
            let entryID = linkingEntryID,
            let plan = dayPlans.first(where: { $0.id == planID }),
            let entry = dayEntries.first(where: { $0.id == entryID })
        else { return }

        PlanLinking.link(entry: entry, to: plan, in: context)
        AppGroup.markDataChanged()
        linkConfirmation = "已关联：\(planBlockTitle(plan)) ↔ \(entry.category?.name ?? "未分类")"
        linkingPlanID = nil
        linkingEntryID = nil
    }

    private func linkModeStatus(trackWidth: CGFloat) -> some View {
        let text: String
        if let linkConfirmation {
            text = linkConfirmation
        } else if linkingPlanID != nil {
            text = "已选计划，请点击一个实际时间块"
        } else if linkingEntryID != nil {
            text = "已选实际，请点击一个计划时间块"
        } else if linkingMemoID != nil {
            text = "已选待办，请点击一个实际时间块"
        } else {
            text = "依次点击一个计划和一个实际时间块"
        }
        return Text(text)
            .font(.system(size: 9, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(.white)
            .background(Color.black.opacity(0.72), in: Capsule())
            .frame(width: trackWidth * 2 + labelWidth)
            .offset(y: 2)
            .allowsHitTesting(false)
    }

    // MARK: - Floating memo menu (pure todos = Memo)

    private func floatingMemoMenu(trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        let memos = dayMemos
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { memoMenuOpen.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "note.text")
                    Text("待办 \(memos.count)")
                    Image(systemName: memoMenuOpen ? "chevron.up" : "chevron.down")
                }
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .foregroundStyle(.white)
                .background(Color.black.opacity(0.7), in: Capsule())
            }
            .buttonStyle(.plain)

            if memoMenuOpen {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(memos) { memo in
                            memoMenuItem(memo, trackWidth: trackWidth, hourHeight: hourHeight)
                        }
                    }
                    .padding(6)
                }
                .frame(width: trackWidth - 4, height: min(CGFloat(memos.count) * 40 + 12, hourHeight * 9))
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                // A long press has already claimed the touch; letting the
                // scroll view also react would fight the drag.
                .scrollDisabled(memoDrag != nil)
            }
        }
        .frame(width: trackWidth, alignment: .topLeading)
        .padding(.top, 14)
        .padding(.leading, 2)
    }

    private func memoMenuItem(_ memo: Memo, trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        let isDone = memo.done
        let isDragging = memoDrag?.memoID == memo.id
        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 8))
                .foregroundStyle(.tertiary)
            Text(memo.text.isEmpty ? "（空白待办）" : memo.text)
                .font(.system(size: 10))
                .lineLimit(2)
                .strikethrough(isDone)
                .foregroundStyle(isDone ? .secondary : .primary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 6))
        .opacity(isDragging ? 0.35 : 1)
        .contentShape(Rectangle())
        .frame(height: 32)
        .gesture(memoDragGesture(memo, trackWidth: trackWidth, hourHeight: hourHeight))
    }

    /// One gesture handles hold-then-drag *and* tap, so they cannot conflict.
    /// Attaching a separate `.onTapGesture` alongside a sequenced long-press
    /// drag makes SwiftUI arbitrate between two recognizers on the same view
    /// and, in practice, neither one fires reliably — mirroring BlockTrack,
    /// both intents live in a single DragGesture instead.
    private func memoDragGesture(_ memo: Memo, trackWidth: CGFloat, hourHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(spaceName))
            .onChanged { value in
                let held = value.time.timeIntervalSince(memoPressStart ?? value.time)
                if memoPressStart == nil {
                    memoPressStart = value.time
                    return
                }
                // Only a deliberate hold starts a drag; a quick tap falls
                // through to the mode's own handling in onEnded.
                if memoDrag?.memoID != memo.id {
                    guard held >= memoHoldToDrag else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    memoDrag = MemoDragState(memoID: memo.id, text: memo.text, location: value.location)
                }
                memoDrag?.location = value.location
                memoDrag?.target = dropTarget(at: value.location, trackWidth: trackWidth, hourHeight: hourHeight)
            }
            .onEnded { value in
                defer { memoDrag = nil; memoPressStart = nil }
                if let drag = memoDrag, drag.memoID == memo.id {
                    if let target = drag.target {
                        commitMemoDrop(memo, to: target)
                    }
                    return
                }
                if hypot(value.translation.width, value.translation.height) < 10 {
                    handleMemoTap(memo)
                }
            }
    }

    /// Resolves where a dragged memo would land, or nil when the finger is
    /// outside the 24-hour grid.
    private func dropTarget(at point: CGPoint, trackWidth: CGFloat, hourHeight: CGFloat) -> MemoDropTarget? {
        guard point.y >= 0, point.y <= hourHeight * 24,
              point.x >= 0, point.x <= trackWidth * 2 + labelWidth else { return nil }
        let (side, minute) = hit(at: point, trackWidth: trackWidth, hourHeight: hourHeight)

        if side == .plan, let existing = dayPlans.first(where: { minute >= $0.startMin && minute < $0.endMin }) {
            return MemoDropTarget(isPlanSide: true, startMin: existing.startMin, endMin: existing.endMin, ontoExistingBlock: true)
        }

        let snapped = GranularitySnapping.snap(minute: minute, granularity: granularity)
        let range = MemoPlanConversion.range(startMin: snapped, granularity: granularity)
        return MemoDropTarget(isPlanSide: side == .plan, startMin: range.start, endMin: range.end, ontoExistingBlock: false)
    }

    private func commitMemoDrop(_ memo: Memo, to target: MemoDropTarget) {
        if target.isPlanSide {
            if target.ontoExistingBlock,
               let plan = dayPlans.first(where: { $0.startMin == target.startMin && $0.endMin == target.endMin }) {
                MemoPlanConversion.assign(memo, to: plan, in: context)
            } else {
                MemoPlanConversion.convert(
                    memo,
                    day: day,
                    category: memoDropCategory,
                    startMin: target.startMin,
                    endMin: target.endMin,
                    in: context
                )
            }
        } else {
            var endMin = target.endMin
            if isToday { endMin = min(endMin, nowMinuteOfDay()) }
            guard endMin > target.startMin,
                  let entry = MemoConversion.convert(
                    memo,
                    day: day,
                    category: memoDropCategory,
                    startMin: target.startMin,
                    endMin: endMin,
                    in: context
                  )
            else { return }
            _ = entry
            memo.setDone(true)
            try? context.save()
        }
        AppGroup.markDataChanged()
    }

    private var memoDropCategory: Category? {
        categories.first
    }

    /// Chip following the finger plus the highlighted landing slot.
    @ViewBuilder
    private func memoDragOverlay(trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        if let drag = memoDrag {
            ZStack(alignment: .topLeading) {
                if let target = drag.target {
                    let baseX = target.isPlanSide ? 0 : trackWidth + labelWidth
                    ForEach(
                        Array(minutesToSegments(startMin: target.startMin, endMin: target.endMin).enumerated()),
                        id: \.offset
                    ) { _, seg in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.accentColor.opacity(target.ontoExistingBlock ? 0.30 : 0.22))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3)
                                    .strokeBorder(Color.accentColor, lineWidth: 2)
                            )
                            .frame(width: max(3, seg.widthFrac * trackWidth), height: max(4, hourHeight - 2))
                            .offset(x: baseX + seg.leftFrac * trackWidth, y: CGFloat(seg.hour) * hourHeight + 1)
                    }
                }

                Text(dragChipText(drag))
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .foregroundStyle(.white)
                    .background(Color.accentColor, in: Capsule())
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .fixedSize()
                    .offset(x: drag.location.x + 10, y: drag.location.y - 30)
            }
            .allowsHitTesting(false)
            .zIndex(60)
        }
    }

    private func dragChipText(_ drag: MemoDragState) -> String {
        let title = drag.text.isEmpty ? "（空白待办）" : drag.text
        guard let target = drag.target else { return title }
        if target.ontoExistingBlock {
            return "→ 并入 \(minuteToHHMM(target.startMin)) 计划"
        }
        let track = target.isPlanSide ? "计划" : "实际"
        return "→ \(track) \(minuteToHHMM(target.startMin))–\(minuteToHHMM(target.endMin))"
    }

    private func handleMemoTap(_ memo: Memo) {
        switch mode {
        case .complete:
            toggleMemoDone(memo)
        case .link:
            linkingPlanID = nil
            linkingMemoID = memo.id
            linkMemoIfPossible()
        default:
            break
        }
    }

    private func toggleMemoDone(_ memo: Memo) {
        memo.setDone(!memo.done)
        try? context.save()
        AppGroup.markDataChanged()
    }

    private func linkMemoIfPossible() {
        guard
            let memoID = linkingMemoID,
            let entryID = linkingEntryID,
            let memo = dayMemos.first(where: { $0.id == memoID }),
            let entry = dayEntries.first(where: { $0.id == entryID })
        else { return }
        // Always ask: convert-and-overwrite, link-only, or cancel.
        pendingMemoAction = MemoLinkConfirm(memo: memo, entry: entry)
    }

    private func trackX(for side: OverlaySide, trackWidth: CGFloat) -> CGFloat {
        side == .plan ? 0 : trackWidth + labelWidth
    }

    private func selectionOverlay(_ sel: (side: OverlaySide, startMin: Int, endMin: Int), trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        let segs = minutesToSegments(startMin: sel.startMin, endMin: sel.endMin)
        let baseX = trackX(for: sel.side, trackWidth: trackWidth)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                    .background(RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.18)))
                    .frame(width: max(2, seg.widthFrac * trackWidth), height: max(3, hourHeight - 2))
                    .offset(x: baseX + seg.leftFrac * trackWidth, y: CGFloat(seg.hour) * hourHeight + 1)
            }
            if let first = segs.first {
                Text("\(minuteToHHMM(sel.startMin)) – \(minuteToHHMM(sel.endMin))")
                    .font(.system(size: 9))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .offset(
                        x: max(0, baseX + first.leftFrac * trackWidth - 8),
                        y: max(0, CGFloat(first.hour) * hourHeight - 15)
                    )
            }
        }
    }

    private func paletteColumn(availableHeight: CGFloat) -> some View {
        let spacing: CGFloat = 4
        let gapHeight = spacing * CGFloat(max(0, categories.count - 1))
        let fillHeight = categories.isEmpty
            ? CGFloat(30)
            : max(30, (availableHeight - gapHeight) / CGFloat(categories.count))

        return ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: spacing) {
                ForEach(categories) { category in
                    Button {
                        assignSelection(to: category)
                    } label: {
                        Text(category.name)
                            .font(.system(size: 11, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.65)
                            .frame(maxWidth: .infinity)
                            .frame(height: fillHeight)
                            .background(Color(hex: category.colorHex))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var modeTabs: some View {
        VStack(spacing: 3) {
            ForEach(PlanOverlayInteractionMode.allCases, id: \.self) { option in
                Button {
                    mode = option
                } label: {
                    Text(option.symbol)
                        .font(.system(size: option == .record ? 18 : 16))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(mode == option ? Color.accentColor : Color(.systemGray5))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.accessibilityLabel)
                .accessibilityAddTraits(mode == option ? .isSelected : [])
            }
        }
    }

    // MARK: - Coordinate mapping (mirrors source pxToOverlayMinute)

    private func hit(at point: CGPoint, trackWidth: CGFloat, hourHeight: CGFloat) -> (side: OverlaySide, minute: Int) {
        var hour = Int(point.y / hourHeight)
        hour = max(0, min(23, hour))
        let side: OverlaySide
        var frac: CGFloat
        if point.x < trackWidth {
            side = .plan
            frac = point.x / trackWidth
        } else if point.x < trackWidth + labelWidth {
            side = (point.x - trackWidth) < labelWidth / 2 ? .plan : .actual
            frac = side == .plan ? 1 : 0
        } else {
            side = .actual
            frac = (point.x - trackWidth - labelWidth) / trackWidth
        }
        frac = max(0, min(1, frac))
        return (side, hour * 60 + Int(frac * 60))
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    private func minuteIsOnBlock(_ minute: Int, side: OverlaySide) -> Bool {
        let list = side == .plan ? planBlocks() : actualBlocks()
        return list.contains { minute >= $0.startMin && minute < $0.endMin }
    }

    // MARK: - Gestures

    private func selectGesture(trackWidth: CGFloat, hourHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard mode != .complete, mode != .link else { return }
                if dragAnchor == nil {
                    let start = hit(at: value.startLocation, trackWidth: trackWidth, hourHeight: hourHeight)
                    // Starting exactly on a block belongs to that block's own
                    // move/resize gesture, so a selection can only start on
                    // blank space. This is purely gesture-conflict avoidance —
                    // dragging a selection *across* a block afterward, and
                    // therefore overlapping it, is exactly what the overwrite
                    // confirmation below is for.
                    if mode == .viewMove {
                        guard !minuteIsOnBlock(start.minute, side: start.side) else { return }
                    }
                    var snapped = GranularitySnapping.snap(minute: start.minute, granularity: granularity)
                    if start.side == .actual && isToday {
                        snapped = min(snapped, nowMinuteOfDay())
                    }
                    dragAnchor = (start.side, snapped)
                }
                guard let anchor = dragAnchor else { return }
                var current = GranularitySnapping.snap(
                    minute: hit(at: value.location, trackWidth: trackWidth, hourHeight: hourHeight).minute,
                    granularity: granularity
                )
                if anchor.side == .actual && isToday {
                    current = min(current, nowMinuteOfDay())
                }
                let s = min(anchor.minute, current)
                let e = max(anchor.minute, current)
                selection = (anchor.side, s, e == s ? min(1440, s + granularity) : e)
            }
            .onEnded { _ in
                dragAnchor = nil
                if mode == .complete || mode == .link { selection = nil }
            }
    }

    /// The subscribed-calendar layer owns taps so it can offer Hide/Complete.
    /// A deliberate drag in record mode still has to create a plan selection,
    /// even when it begins on top of a feed event.
    private func recordSelectionGesture(trackWidth: CGFloat, hourHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard mode == .record else { return }
                if dragAnchor == nil {
                    let start = hit(at: value.startLocation, trackWidth: trackWidth, hourHeight: hourHeight)
                    var snapped = GranularitySnapping.snap(minute: start.minute, granularity: granularity)
                    if start.side == .actual && isToday {
                        snapped = min(snapped, nowMinuteOfDay())
                    }
                    dragAnchor = (start.side, snapped)
                }
                guard let anchor = dragAnchor else { return }
                var current = GranularitySnapping.snap(
                    minute: hit(at: value.location, trackWidth: trackWidth, hourHeight: hourHeight).minute,
                    granularity: granularity
                )
                if anchor.side == .actual && isToday {
                    current = min(current, nowMinuteOfDay())
                }
                let start = min(anchor.minute, current)
                let end = max(anchor.minute, current)
                selection = (anchor.side, start, end == start ? min(1440, start + granularity) : end)
            }
            .onEnded { _ in
                if mode == .record { dragAnchor = nil }
            }
    }

    private func toggleCompletion(of plan: PlanEntry) {
        let isDone = PlanCompletionService.isDone(
            plan,
            on: day,
            completions: allCompletions
        )
        PlanCompletionService.setDone(
            !isDone,
            for: plan,
            on: day,
            completions: allCompletions,
            in: context
        )
    }

    /// Recurring plans that recording over [startMin, endMin) would delete
    /// outright, together with everything they have ever completed.
    private func destroyedRecurringPlans(startMin: Int, endMin: Int) -> [PlanEntry] {
        let occupying = PlanAssignment.overlappingDayPlans(
            startMin: startMin, endMin: endMin, day: day, in: context
        )
        let overlapping = occupying.map(\.plan)
        // Effective times again — whether a plan is *destroyed* rather than
        // trimmed depends on where it actually sits today.
        let candidates = occupying.map {
            PlanOverwriteImpact.Candidate(
                id: $0.plan.id,
                startMin: $0.startMin,
                endMin: $0.endMin,
                isRecurring: PlanCompletionService.isRecurring($0.plan)
            )
        }
        let doomedIDs = Set(
            PlanOverwriteImpact
                .destroyedRecurring(among: candidates, startMin: startMin, endMin: endMin)
                .map(\.id)
        )
        return overlapping.filter { doomedIDs.contains($0.id) }
    }

    private func recurringWarningText(_ plan: PlanEntry) -> String {
        let completed = PlanCompletionService.completedDates(for: plan, completions: allCompletions).count
        let title = planBlockTitle(plan)
        return completed > 0
            ? "⚠️ 重复待办「\(title)」将被删除，含 \(completed) 次完成记录"
            : "⚠️ 重复待办「\(title)」将被删除"
    }

    private func assignSelection(to category: Category) {
        guard let sel = selection else {
            switchCurrentTracking(to: category)
            return
        }
        if mode == .record {
            switch sel.side {
            case .plan:
                // Record mode normally commits without asking, but wiping out a
                // recurring todo also destroys its completion history, so that
                // one case always stops for confirmation.
                let doomed = destroyedRecurringPlans(startMin: sel.startMin, endMin: sel.endMin)
                if !doomed.isEmpty {
                    pendingOverwrite = PendingOverwrite(
                        category: category,
                        kind: .plan(startMin: sel.startMin, endMin: sel.endMin),
                        rangeText: "\(minuteToHHMM(sel.startMin)) – \(minuteToHHMM(sel.endMin))",
                        itemDescriptions: doomed.map(recurringWarningText)
                    )
                    return
                }
                PlanAssignment.commit(
                    category: category,
                    day: day,
                    startMin: sel.startMin,
                    endMin: sel.endMin,
                    in: context
                )
            case .actual:
                let dayStart = Calendar.current.startOfDay(for: day)
                let startTs = dayStart.addingTimeInterval(Double(sel.startMin) * 60)
                var endTs = dayStart.addingTimeInterval(Double(sel.endMin) * 60)
                if isToday { endTs = min(endTs, .now) }
                if endTs > startTs {
                    LogAssignment.commit(category: category, startTs: startTs, endTs: endTs, in: context)
                }
            }
            selection = nil
            return
        }
        switch sel.side {
        case .plan:
            let overlapping = PlanAssignment.overlappingPlans(startMin: sel.startMin, endMin: sel.endMin, day: day, in: context)
            if overlapping.isEmpty {
                PlanAssignment.commit(category: category, day: day, startMin: sel.startMin, endMin: sel.endMin, in: context)
                selection = nil
            } else {
                // Recurring todos that would be destroyed are called out
                // first and explicitly — they are the irreversible part.
                let doomedIDs = Set(destroyedRecurringPlans(startMin: sel.startMin, endMin: sel.endMin).map(\.id))
                let warnings = overlapping.filter { doomedIDs.contains($0.id) }.map(recurringWarningText)
                let others = overlapping.filter { !doomedIDs.contains($0.id) }
                    .map { "\($0.category?.name ?? "未分类") \(minuteToHHMM($0.startMin))–\(minuteToHHMM($0.endMin))" }
                pendingOverwrite = PendingOverwrite(
                    category: category,
                    kind: .plan(startMin: sel.startMin, endMin: sel.endMin),
                    rangeText: "\(minuteToHHMM(sel.startMin)) – \(minuteToHHMM(sel.endMin))",
                    itemDescriptions: warnings + others
                )
            }
        case .actual:
            let dayStart = Calendar.current.startOfDay(for: day)
            let startTs = dayStart.addingTimeInterval(Double(sel.startMin) * 60)
            var endTs = dayStart.addingTimeInterval(Double(sel.endMin) * 60)
            if isToday { endTs = min(endTs, .now) }
            guard endTs > startTs else { selection = nil; return }
            let overlapping = LogAssignment.overlappingEntries(startTs: startTs, endTs: endTs, in: context)
            if overlapping.isEmpty {
                LogAssignment.commit(category: category, startTs: startTs, endTs: endTs, in: context)
                selection = nil
            } else {
                pendingOverwrite = PendingOverwrite(
                    category: category,
                    kind: .actual(startTs: startTs, endTs: endTs),
                    rangeText: "\(startTs.formatted(.dateTime.hour().minute())) – \(endTs.formatted(.dateTime.hour().minute()))",
                    itemDescriptions: overlapping.map { entry in
                        let start = entry.startTs.formatted(.dateTime.hour().minute())
                        let end = entry.endTs?.formatted(.dateTime.hour().minute()) ?? "现在"
                        return "\(entry.category?.name ?? "未分类") \(start)–\(end)"
                    }
                )
            }
        }
    }

    private func switchCurrentTracking(to category: Category) {
        let now = Date.now
        TrackingService.start(category: category, in: context, now: now)
        AppGroup.markDataChanged()
        Task { @MainActor in
            await WidgetRefresher.refreshAllAwaitingActivityUpdate(context: context, now: now)
        }
    }

    // MARK: - Now Indicator

    private func nowIndicator(trackWidth: CGFloat, hourHeight: CGFloat, date: Date) -> some View {
        let minute = nowMinuteOfDay(at: date)
        let hour = minute / 60
        let frac = CGFloat(minute % 60) / 60.0
        let y = CGFloat(hour) * hourHeight
        let x = frac * trackWidth
        let actualX = trackWidth + labelWidth + x
        let timeStr = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))

        return ZStack(alignment: .topLeading) {
            // Plan track line
            Rectangle()
                .fill(Color.red.opacity(0.7))
                .frame(width: 1.5, height: hourHeight)
                .offset(x: x - 0.75, y: y)
            // Actual track line
            Rectangle()
                .fill(Color.red.opacity(0.7))
                .frame(width: 1.5, height: hourHeight)
                .offset(x: actualX - 0.75, y: y)
            // Dot on plan track
            Circle()
                .fill(Color.red)
                .frame(width: 7, height: 7)
                .offset(x: x - 3.5, y: y - 3.5)
            // Dot on actual track
            Circle()
                .fill(Color.red)
                .frame(width: 7, height: 7)
                .offset(x: actualX - 3.5, y: y - 3.5)
            // Connector line across hour label
            Rectangle()
                .fill(Color.red.opacity(0.35))
                .frame(width: labelWidth, height: 1)
                .offset(x: trackWidth, y: y)
            // Time label
            Text(timeStr)
                .font(.system(size: 7, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .padding(.horizontal, 3)
                .padding(.vertical, 1)
                .background(Color.red, in: Capsule())
                .offset(x: trackWidth, y: y + 2)
        }
    }
}
