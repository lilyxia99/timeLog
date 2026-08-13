import SwiftUI
import SwiftData

struct EntryEditorCard: View {
    @Bindable var entry: TimeEntry
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \PlanEntry.startMin) private var plans: [PlanEntry]
    @Query(sort: \TimeEntry.startTs) private var allEntries: [TimeEntry]
    @Query private var skippedOccurrences: [PlanSkippedOccurrence]
    @Query private var irregularOccurrences: [IrregularOccurrence]
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost

    let showsNotesEditor: Bool
    let onDelete: () -> Void

    @State private var draftNotes: String = ""
    @State private var notesEditing = false
    @State private var pendingMerge: TimeEntryMergePreview?
    @State private var isSplitting = false
    @State private var splitDate = Date()
    @State private var showPlanPicker = false

    init(
        entry: TimeEntry,
        showsNotesEditor: Bool = true,
        onDelete: @escaping () -> Void = {}
    ) {
        self.entry = entry
        self.showsNotesEditor = showsNotesEditor
        self.onDelete = onDelete
        self._draftNotes = State(initialValue: entry.notes)
    }

    private var availableDayPlans: [PlanEntry] {
        // The same list the day itself shows, so irregular series (备课、背菜…)
        // can be linked too — they follow no rule, so a rule-based lookup
        // never offered them.
        PlanDayList.sortedPlans(
            on: entry.startTs,
            plans: plans,
            skipped: skippedOccurrences,
            irregular: irregularOccurrences
        )
    }

    @ViewBuilder
    private var splitSection: some View {
        if entry.endTs != nil {
            HStack(spacing: 6) {
                Button {
                    splitDate = TimeEntrySplit.midpoint(of: entry)
                    isSplitting.toggle()
                } label: {
                    Text("✂︎ 拆分为两段")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if isSplitting, let end = entry.endTs {
                VStack(alignment: .leading, spacing: 6) {
                    Text("拆分时间点")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    DatePicker("", selection: $splitDate, in: entry.startTs...end, displayedComponents: [.hourAndMinute])
                        .labelsHidden()
                    HStack(spacing: 6) {
                        Button("取消") {
                            isSplitting = false
                        }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity)
                        Button {
                            commitSplit()
                        } label: {
                            Text("确认")
                        }
                        .font(.caption.bold())
                        .buttonStyle(.borderedProminent)
                        .disabled(splitDate <= entry.startTs || splitDate >= end)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(10)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(entry.startTs.formatted(date: .numeric, time: .omitted)) · \(entry.category?.name ?? "未分类")")
                        .font(.subheadline.bold())
                    Text("\(hhmm(entry.startTs)) – \(entry.endTs.map(hhmm) ?? "现在")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    showPlanPicker = true
                } label: {
                    Image(systemName: entry.linkedPlan == nil ? "link" : "link.circle.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                // A sheet, not a popover: forced into a popover it was clipped
                // by the half-height sheet it was presented from, so the last
                // few todos could not be reached without going full screen.
                .sheet(isPresented: $showPlanPicker) {
                    planPicker
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                }
                Button(role: .destructive) {
                    context.delete(entry)
                    save()
                    onDelete()
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    onDelete()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            DatePicker("日期", selection: entryDateBinding, displayedComponents: [.date])
                .font(.caption)

            HStack(spacing: 8) {
                DatePicker("", selection: $entry.startTs, displayedComponents: [.hourAndMinute])
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)

                if entry.endTs != nil {
                    Text("–")
                        .foregroundStyle(.secondary)
                    DatePicker("", selection: Binding(
                        get: { entry.endTs ?? entry.startTs },
                        set: { entry.endTs = $0; save() }
                    ), displayedComponents: [.hourAndMinute])
                    .labelsHidden()
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text("进行中")
                        .font(.caption.bold())
                        .foregroundStyle(.red)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            CategoryChoicePicker(
                categories: categories,
                selection: Binding(
                    get: { entry.category },
                    set: { entry.category = $0 }
                ),
                onChange: save
            )

            HStack(spacing: 6) {
                Button {
                    prepareMerge(.previous)
                } label: {
                    Text("↑ 合并上一项")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(previousEntry == nil)

                Button {
                    prepareMerge(.next)
                } label: {
                    Text("↓ 合并下一项")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(nextEntry == nil)
            }

            splitSection

            if showsNotesEditor {
                Text(draftNotes.isEmpty ? "备注…" : draftNotes)
                    .font(.callout)
                    .foregroundStyle(draftNotes.isEmpty ? .secondary : .primary)
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .topLeading)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(10)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        noteEditCenter.open(NoteEditRequest(
                            id: entry.id,
                            subtitle: entry.category?.name ?? "未分类",
                            initialText: entry.notes,
                            onCommit: { text in
                                draftNotes = text
                                commitNotes()
                            }
                        ), host: noteEditHost)
                    }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color(.separator).opacity(0.35), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
        .onChange(of: entry.startTs) { save() }
        .onChange(of: entry.endTs) { save() }
        .onChange(of: entry.id) { draftNotes = entry.notes }
        // State(initialValue:) in init is ignored when SwiftUI reuses view
        // identity, leaving a stale draft that onDisappear would write back
        // over newer notes. Always resync from the model on appear.
        .onAppear { draftNotes = entry.notes }
        .onChange(of: notesEditing) { _, editing in
            if !editing { commitNotes() }
        }
        .onDisappear { commitNotes() }
        .alert(
            "确认合并时间块？",
            isPresented: Binding(
                get: { pendingMerge != nil },
                set: { if !$0 { pendingMerge = nil } }
            ),
            presenting: pendingMerge
        ) { preview in
            Button("取消", role: .cancel) { pendingMerge = nil }
            Button("确认合并") { commitMerge(preview) }
        } message: { preview in
            Text(preview.confirmationText)
        }
    }

    private var planPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("关联计划时间块").font(.headline)
                Spacer()
                Button("完成") { showPlanPicker = false }.font(.caption.bold())
            }
            Button("不关联", role: .destructive) {
                entry.setLinkedPlan(nil)
                save()
                showPlanPicker = false
            }
            .buttonStyle(.bordered)
            if availableDayPlans.isEmpty {
                Text("当前日期无待办事项")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 100)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(availableDayPlans) { plan in
                            Button {
                                entry.setLinkedPlan(plan)
                                save()
                                showPlanPicker = false
                            } label: {
                                HStack {
                                    Text(planTitle(plan)).font(.subheadline)
                                    Spacer()
                                    if entry.linkedPlanID == plan.id { Image(systemName: "checkmark") }
                                }
                                .padding(10)
                                .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.visible)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func commitNotes() {
        guard draftNotes != entry.notes else { return }
        entry.notes = draftNotes
        save()
    }

    private func save() {
        try? context.save()
        WidgetRefresher.refreshAll(context: context)
    }

    private func commitSplit() {
        commitNotes()
        guard let end = entry.endTs, splitDate > entry.startTs, splitDate < end else {
            isSplitting = false
            return
        }
        _ = TimeEntrySplit.split(entry: entry, at: splitDate, in: context)
        isSplitting = false
        try? context.save()
        AppGroup.markDataChanged()
        Task { @MainActor in
            await WidgetRefresher.refreshAllAwaitingActivityUpdate(context: context)
        }
    }

    private var entryDateBinding: Binding<Date> {
        Binding(
            get: { entry.startTs },
            set: { newDay in
                let calendar = Calendar.current
                let oldDay = calendar.startOfDay(for: entry.startTs)
                let targetDay = calendar.startOfDay(for: newDay)
                let offset = targetDay.timeIntervalSince(oldDay)
                entry.startTs = entry.startTs.addingTimeInterval(offset)
                if let end = entry.endTs {
                    entry.endTs = end.addingTimeInterval(offset)
                }
                save()
            }
        )
    }

    private var sameDayEntries: [TimeEntry] {
        allEntries
            .filter { Calendar.current.isDate($0.startTs, inSameDayAs: entry.startTs) && $0.id != entry.id }
            .sorted { $0.startTs < $1.startTs }
    }

    private var previousEntry: TimeEntry? {
        sameDayEntries.last { ($0.endTs ?? $0.startTs) <= entry.startTs }
    }

    private var nextEntry: TimeEntry? {
        let end = entry.endTs ?? entry.startTs
        return sameDayEntries.first { $0.startTs >= end }
    }

    private func prepareMerge(_ direction: TimeEntryMergeDirection) {
        commitNotes()
        let neighbor = direction == .previous ? previousEntry : nextEntry
        guard let neighbor else { return }
        pendingMerge = TimeEntryMerge.preview(current: entry, neighbor: neighbor, direction: direction)
    }

    private func commitMerge(_ preview: TimeEntryMergePreview) {
        guard let neighbor = allEntries.first(where: { $0.id == preview.neighborID }) else {
            pendingMerge = nil
            return
        }
        TimeEntryMerge.apply(current: entry, neighbor: neighbor, direction: preview.direction)
        context.delete(neighbor)
        draftNotes = entry.notes
        pendingMerge = nil
        try? context.save()
        AppGroup.markDataChanged()
        Task { @MainActor in
            await WidgetRefresher.refreshAllAwaitingActivityUpdate(context: context)
        }
    }

    private func planTitle(_ plan: PlanEntry) -> String {
        let timeStr = String(format: "%02d:%02d", plan.startMin / 60, plan.startMin % 60)
        let name = plan.todo.isEmpty ? (plan.category?.name ?? "未分类") : plan.todo
        return "[\(timeStr)] \(name)"
    }

    private func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}
