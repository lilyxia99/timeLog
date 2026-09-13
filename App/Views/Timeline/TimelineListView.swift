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
    let isActive: Bool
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

    // The rows and gap calculation only need minute precision. Running the
    // whole list every second became increasingly expensive on a long day;
    // the two second-bearing labels below use a local TimelineView instead.
    private let ticker = Timer.publish(every: 60, on: .main, in: .common).autoconnect()
    private let topAnchorID = "timeline-list-top"
    private let bottomAnchorID = "timeline-list-bottom"

    init(day: Date, noteFocusSignal: Int = 0, isActive: Bool = true) {
        self.day = day
        self.noteFocusSignal = noteFocusSignal
        self.isActive = isActive
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: day)
        let lower = calendar.date(byAdding: .day, value: -1, to: dayStart) ?? dayStart
        let upper = calendar.date(byAdding: .day, value: 2, to: dayStart) ?? dayStart.addingTimeInterval(2 * 86_400)
        _allEntries = Query(
            filter: #Predicate<TimeEntry> { $0.startTs >= lower && $0.startTs < upper },
            sort: [SortDescriptor(\.startTs)]
        )
    }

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
            if isActive && !isAnyNotesEditing { now = date }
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
                let didStop = TrackingService.stop(in: context)
                shouldContinuePreviousOnNextStart = true
                WidgetRefresher.refreshAll(context: context, forceGoalReminders: true)
                if didStop {
                    WidgetRefresher.reloadGoalAndMedalWidgets()
                }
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
            if isActive {
                SwiftUI.TimelineView(.periodic(from: now, by: 1)) { timeline in
                    Text(timeline.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)))
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.red)
                }
            } else {
                Text(now.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.red)
            }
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
            isActive: isActive,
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
                            TrackingService.startContinuingPrevious(
                                category: category,
                                in: context,
                                onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
                            )
                            shouldContinuePreviousOnNextStart = false
                        } else {
                            TrackingService.start(
                                category: category,
                                in: context,
                                onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
                            )
                        }
                        WidgetRefresher.refreshAll(context: context, forceGoalReminders: true)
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
    let isActive: Bool
    let isExpanded: Bool
    let dismissKeyboardSignal: Int
    let beginEditingSignal: Int
    let onEditingChanged: (Bool) -> Void
    let onOpenDetail: () -> Void
    let onCloseDetail: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost

    private var isRunning: Bool { entry.isRunning }
    private func durationMs(at date: Date) -> Double {
        ((entry.endTs ?? date).timeIntervalSince(entry.startTs)) * 1000
    }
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
                            if isRunning && isActive {
                                Circle().fill(.red).frame(width: 7, height: 7)
                            }
                            if isRunning {
                                SwiftUI.TimelineView(.periodic(from: now, by: 1)) { timeline in
                                    Text(TimeFormatting.fmtDur(durationMs(at: timeline.date)))
                                        .font(.subheadline.bold())
                                        .monospacedDigit()
                                        .foregroundStyle(.red)
                                }
                            } else {
                                Text(TimeFormatting.fmtDur(durationMs(at: now)))
                                    .font(.subheadline.bold())
                                    .monospacedDigit()
                            }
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
                    .gesture(entryTapGesture)

                    if !entry.notes.isEmpty {
                        Text(entry.notes)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                            .gesture(entryTapGesture)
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
        .onChange(of: beginEditingSignal) { _, signal in
            guard signal > 0 else { return }
            startEditingNotes()
        }
    }

    private func rowTapped() {
        onOpenDetail()
    }

    /// Make double-tap win over the detail-card tap. Two independent tap
    /// modifiers let the single tap open the old editor on the first touch,
    /// leaving the second touch to interact with that card instead of opening
    /// the shared note panel.
    private var entryTapGesture: some Gesture {
        TapGesture(count: 2)
            .onEnded { startEditingNotes() }
            .exclusively(before: TapGesture().onEnded { rowTapped() })
    }

    private func startEditingNotes() {
        onCloseDetail()
        noteEditCenter.open(NoteEditRequest(
            id: entry.id,
            subtitle: "\(hhmm(entry.startTs))–\(entry.endTs.map(hhmm) ?? "现在") · \(entry.category?.name ?? "未分类")",
            initialText: entry.notes,
            onCommit: { commitNotes($0) }
        ), host: noteEditHost)
    }

    private func commitNotes(_ text: String) {
        guard text != entry.notes else { return }
        entry.notes = text
        // The notes-waterfall widget renders exactly this text, so it has to be
        // told; a bare save left it showing stale notes until its next refresh.
        WidgetRefresher.saveAndSyncWidgets(context)
    }
}
