import SwiftUI
import SwiftData
import Combine

private enum TimelineListItem: Identifiable {
    case row(DayGapOrEntry)
    case summary(DailySummary, timestamp: Date)

    var id: String {
        switch self {
        case .row(let row): return row.id
        case .summary(let summary, _): return "summary-\(summary.id.uuidString)"
        }
    }

    var timestamp: Date {
        switch self {
        case .row(.gap(let start, _)): return start
        case .row(.entry(let entry)): return entry.startTs
        case .summary(_, let timestamp): return timestamp
        }
    }
}

struct TimelineListView: View {
    let day: Date
    var noteFocusSignal: Int = 0
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @Query private var allSummaries: [DailySummary]
    @State private var expandedEntryID: UUID?
    @AppStorage("timelineListSortAscending") private var sortAscending = true
    @State private var now = Date.now
    @State private var shouldContinuePreviousOnNextStart = false
    @State private var isAnyNotesEditing = false
    /// Bumped when a tap lands outside the keyboard, telling whichever row is
    /// editing to save and resign.
    @State private var dismissKeyboardSignal = 0

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let topAnchorID = "timeline-list-top"
    private let bottomAnchorID = "timeline-list-bottom"

    private var isToday: Bool {
        Calendar.current.isDateInToday(day)
    }

    /// The row the widget / Live Activity note button should open: whatever is
    /// being tracked right now, falling back to the most recent entry.
    private var noteFocusEntryID: UUID? {
        TrackingService.runningEntry(in: context)?.id
            ?? TrackingService.latestClosedEntry(in: context)?.id
    }

    private var items: [TimelineListItem] {
        var result = DayEntries.rows(for: day, entries: allEntries, now: now).map(TimelineListItem.row)
        result.append(contentsOf: allSummaries.compactMap { summary in
            guard Calendar.current.isDate(summary.date, inSameDayAs: day) else { return nil }
            return .summary(summary, timestamp: DailySummaryPreferences.timestamp(for: summary))
        })
        result.sort { $0.timestamp < $1.timestamp }
        return sortAscending ? result : result.reversed()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    sortAscending.toggle()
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
            .padding(.vertical, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        Color.clear.frame(height: 1).id(topAnchorID)

                        if !sortAscending {
                            trackingControls
                        }

                        ForEach(items) { item in
                            switch item {
                            case .row(.gap(let start, let end)):
                                if isToday && start >= now {
                                    EmptyView()
                                } else {
                                    gapRow(start: start, end: isToday ? min(end, now) : end)
                                }
                            case .row(.entry(let entry)):
                                entryRow(entry)
                            case .summary(let summary, let timestamp):
                                DailySummaryEditorRow(summary: summary, timestamp: timestamp)
                            }
                        }

                        if sortAscending {
                            trackingControls
                        }

                        Color.clear.frame(height: 1).id(bottomAnchorID)
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 12)
                }
                .onAppear {
                    DailySummaryStore.ensureSummaries(on: day, in: context)
                    scrollToDefault(using: proxy)
                }
                .onChange(of: day) {
                    DailySummaryStore.ensureSummaries(on: day, in: context)
                    scrollToDefault(using: proxy)
                }
                .onChange(of: sortAscending) {
                    scrollToDefault(using: proxy)
                }
            }
        }
        // While a notes editor has the keyboard up, the per-second refresh
        // re-lays-out the focused field every tick; third-party keyboard
        // extensions (e.g. 微信键盘) are fragile during their attach handshake
        // and this churn can kill them. Pause the clock while editing.
        .onReceive(ticker) { date in
            if !isAnyNotesEditing { now = date }
        }
        // Tapping off the content saves and puts the keyboard away.
        //
        // Deliberately NOT a `.all` simultaneous gesture on the whole view:
        // that swallowed every touch while editing, including double-taps
        // inside the text editor, so selecting a word became "exit editing".
        // A gesture on the background only leaves the editor's own taps alone.
        .background(
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    if isAnyNotesEditing { dismissKeyboardSignal += 1 }
                }
        )
    }

    @ViewBuilder
    private var trackingControls: some View {
        if isToday {
            nowBanner
        }

        if TrackingService.runningEntry(in: context) != nil {
            Button {
                TrackingService.stop(in: context)
                shouldContinuePreviousOnNextStart = true
                WidgetRefresher.refreshAll(context: context)
            } label: {
                Text("■ 完成本项，记录下一项")
                    .font(.subheadline.bold())
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color(.systemGray5))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        } else {
            idleStartChips
        }
    }

    private func scrollToDefault(using proxy: ScrollViewProxy) {
        Task { @MainActor in
            await Task.yield()
            proxy.scrollTo(
                sortAscending ? bottomAnchorID : topAnchorID,
                anchor: sortAscending ? .bottom : .top
            )
        }
    }

    private var nowBanner: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.red).frame(width: 6, height: 6)
            Rectangle().fill(Color.red.opacity(0.4)).frame(height: 1)
            Text(now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)))
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.red)
            Rectangle().fill(Color.red.opacity(0.4)).frame(height: 1)
            Circle().fill(Color.red).frame(width: 6, height: 6)
        }
    }

    // MARK: - Rows

    private func timeColumn(top: String, bottom: String) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text(top)
            Text(bottom)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .frame(width: 38, alignment: .trailing)
    }

    private func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private func gapRow(start: Date, end: Date) -> some View {
        HStack(alignment: .top, spacing: 8) {
            timeColumn(top: hhmm(start), bottom: hhmm(end))
            Button {
                let entry = TimeEntry(category: categories.first, startTs: start, endTs: end, notes: "")
                context.insert(entry)
                WidgetRefresher.saveAndSyncWidgets(context)
                expandedEntryID = entry.id
            } label: {
                Text("未记录 · \(TimeFormatting.fmtDur(end.timeIntervalSince(start) * 1000))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color(.systemGray4), style: StrokeStyle(lineWidth: 1, dash: [4]))
                    )
            }
            .buttonStyle(.plain)
        }
    }

    private func entryRow(_ entry: TimeEntry) -> some View {
        TimelineEntryRow(
            entry: entry,
            now: now,
            isExpanded: expandedEntryID == entry.id,
            dismissKeyboardSignal: dismissKeyboardSignal,
            beginEditingSignal: entry.id == noteFocusEntryID ? noteFocusSignal : 0,
            onEditingChanged: { editing in
                isAnyNotesEditing = editing
            },
            onOpenDetail: {
                expandedEntryID = expandedEntryID == entry.id ? nil : entry.id
            },
            onCloseDetail: {
                expandedEntryID = nil
            }
        )
    }

    private var idleStartChips: some View {
        VStack(spacing: 8) {
            Text("点击下方分类，开始不间断记录")
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(categories) { category in
                    Button {
                        if shouldContinuePreviousOnNextStart {
                            TrackingService.startContinuingPrevious(category: category, in: context)
                            shouldContinuePreviousOnNextStart = false
                        } else {
                            TrackingService.start(category: category, in: context)
                        }
                        WidgetRefresher.refreshAll(context: context)
                    } label: {
                        Text(category.name)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color(hex: category.colorHex))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.top, 6)
    }
}

/// Single tap opens the detail card; double tap jumps straight into editing
/// the notes field inline, without the detail card appearing.
private struct TimelineEntryRow: View {
    @Bindable var entry: TimeEntry
    let now: Date
    let isExpanded: Bool
    let dismissKeyboardSignal: Int
    let beginEditingSignal: Int
    let onEditingChanged: (Bool) -> Void
    let onOpenDetail: () -> Void
    let onCloseDetail: () -> Void

    @Environment(\.modelContext) private var context
    @State private var isEditingNotes = false
    @State private var draftNotes: String = ""
    /// Drives the notes editor's first-responder state both ways.
    @State private var notesEditingActive = false

    private var isRunning: Bool { entry.isRunning }
    private var durationMs: Double { ((entry.endTs ?? now).timeIntervalSince(entry.startTs)) * 1000 }
    private var catColor: Color { Color(hex: entry.category?.colorHex ?? "#8B8F97") }

    private func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(hhmm(entry.startTs))
                    Text(entry.endTs.map(hhmm) ?? "现在")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 38, alignment: .trailing)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        HStack(spacing: 4) {
                            if isRunning {
                                Circle().fill(.red).frame(width: 7, height: 7)
                            }
                            Text(TimeFormatting.fmtDur(durationMs))
                                .font(.subheadline.bold())
                                .monospacedDigit()
                                .foregroundStyle(isRunning ? .red : .primary)
                        }
                        Spacer()
                        Text(entry.category?.name ?? "未分类")
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(catColor)
                            .clipShape(Capsule())
                        if !entry.linkedMemos.isEmpty {
                            HStack(spacing: 1) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                if entry.linkedMemos.count > 1 {
                                    Text("\(entry.linkedMemos.count)")
                                        .font(.system(size: 9, weight: .bold))
                                }
                            }
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { startEditingNotes() }
                    .onTapGesture(count: 1) { rowTapped() }

                    if isEditingNotes {
                        NotesEditor(
                            text: $draftNotes,
                            isEditing: $notesEditingActive,
                            placeholder: "备注…",
                            onSubmit: { commitNotes() }
                        )
                        .frame(minHeight: 34)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                        // LazyVStack destroys off-screen rows; commit the
                        // draft before it is lost.
                        .onDisappear { commitNotes() }
                    } else if !entry.notes.isEmpty {
                        Text(entry.notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { startEditingNotes() }
                            .onTapGesture(count: 1) { rowTapped() }
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(.secondarySystemGroupedBackground))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isExpanded ? catColor : (isRunning ? Color.red : Color.clear), lineWidth: 1)
                )
            }

            if isExpanded {
                EntryEditorCard(entry: entry, showsNotesEditor: false) {
                    onCloseDetail()
                }
                .padding(.leading, 46)
            }
        }
        .onChange(of: dismissKeyboardSignal) {
            if isEditingNotes { commitAndDismiss() }
        }
        .onChange(of: beginEditingSignal) { _, signal in
            guard signal > 0, !isEditingNotes else { return }
            startEditingNotes()
        }
    }

    /// A single tap means "save and put the keyboard away" while editing, and
    /// "open the detail card" otherwise.
    private func rowTapped() {
        if isEditingNotes {
            commitAndDismiss()
        } else {
            onOpenDetail()
        }
    }

    private func commitAndDismiss() {
        notesEditingActive = false
        commitNotes()
    }

    private func startEditingNotes() {
        onCloseDetail()
        draftNotes = entry.notes
        isEditingNotes = true
        notesEditingActive = true
        onEditingChanged(true)
    }

    private func commitNotes() {
        guard isEditingNotes else { return }
        isEditingNotes = false
        notesEditingActive = false
        onEditingChanged(false)
        guard draftNotes != entry.notes else { return }
        entry.notes = draftNotes
        // The notes-waterfall widget renders exactly this text, so it has to be
        // told; a bare save left it showing stale notes until its next refresh.
        WidgetRefresher.saveAndSyncWidgets(context)
    }
}
