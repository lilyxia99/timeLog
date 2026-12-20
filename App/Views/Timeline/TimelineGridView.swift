import SwiftUI
import SwiftData

private enum GridInteractionMode: String, CaseIterable {
    case viewMove, record, link

    var symbol: String {
        switch self {
        case .viewMove: return "👀👋"
        case .record: return "📝"
        case .link: return "🔗"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .viewMove: return "查看和移动"
        case .record: return "记录"
        case .link: return "关联分类"
        }
    }
}

private struct PendingOverwrite: Identifiable {
    let id = UUID()
    let category: Category
    let startTs: Date
    let endTs: Date
    let overlapping: [TimeEntry]
}

struct TimelineGridView: View {
    let day: Date
    let isActive: Bool
    @Environment(\.modelContext) private var context
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]

    @AppStorage("timelineGranularity") private var granularity: Int = 15
    @State private var mode: GridInteractionMode = .record
    @State private var selection: (startMin: Int, endMin: Int)?
    @State private var dragAnchorMin: Int?
    @State private var pendingOverwrite: PendingOverwrite?
    @State private var selectedEntryID: UUID?
    @State private var sheetEntry: TimeEntry?
    @State private var nowTick = Date()

    private let labelWidth: CGFloat = 24
    private let spaceName = "timelineGrid"

    init(day: Date, isActive: Bool = true) {
        self.day = day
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

    private var dayEntries: [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }

    private func blocks() -> [GridBlock] {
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
                draggable: !entry.isRunning
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let paletteWidth: CGFloat = 66
                let spacing: CGFloat = 6
                let axisHeight: CGFloat = 12
                let midnightLabelHeight: CGFloat = 12
                let modeTabsHeight: CGFloat = 55
                let paletteToModeSpacing: CGFloat = 4
                let paletteHeight = max(0, geo.size.height - modeTabsHeight - paletteToModeSpacing)
                let gridWidth = max(0, geo.size.width - paletteWidth - spacing - 16)
                let trackWidth = max(1, gridWidth - labelWidth)
                // All 24 hours must fit without scrolling.
                let hourHeight = max(6, (geo.size.height - axisHeight - midnightLabelHeight) / 24)

                HStack(alignment: .top, spacing: spacing) {
                    VStack(spacing: 0) {
                        minuteAxis(trackWidth: trackWidth, height: axisHeight)
                        gridBody(trackWidth: trackWidth, hourHeight: hourHeight)
                    }
                    .frame(width: gridWidth)

                    VStack(spacing: paletteToModeSpacing) {
                        paletteColumn(availableHeight: paletteHeight)
                            .frame(height: paletteHeight)
                        modeTabs
                            .frame(height: modeTabsHeight)
                    }
                    .frame(width: paletteWidth)
                    .frame(height: geo.size.height, alignment: .top)
                }
                .padding(.horizontal, 8)
            }

        }
        .padding(.bottom, 10)
        .onChange(of: day) {
            selection = nil
            selectedEntryID = nil
        }
        .onChange(of: mode) {
            selection = nil
            selectedEntryID = nil
        }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { tick in
            if isActive && isToday { nowTick = tick }
        }
        .sheet(item: $pendingOverwrite) { pending in
            ConfirmOverwriteSheet(
                categoryName: pending.category.name,
                rangeText: rangeText(pending.startTs, pending.endTs),
                itemDescriptions: pending.overlapping.map(overlapDescription),
                onCancel: { pendingOverwrite = nil; selection = nil },
                onOverwrite: {
                    LogAssignment.commit(category: pending.category, startTs: pending.startTs, endTs: pending.endTs, in: context)
                    pendingOverwrite = nil
                    selection = nil
                },
                onFillGapsOnly: {
                    LogAssignment.commitOnlyGaps(category: pending.category, startTs: pending.startTs, endTs: pending.endTs, in: context)
                    pendingOverwrite = nil
                    selection = nil
                }
            )
        }
    }

    private func overlapDescription(_ entry: TimeEntry) -> String {
        let start = entry.startTs.formatted(.dateTime.hour().minute())
        let end = entry.endTs?.formatted(.dateTime.hour().minute()) ?? "现在"
        return "\(entry.category?.name ?? "未分类") \(start)–\(end)"
    }

    private var modeTabs: some View {
        VStack(spacing: 3) {
            ForEach(GridInteractionMode.allCases, id: \.self) { option in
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

    private func minuteAxis(trackWidth: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: labelWidth, height: height)
            ZStack(alignment: .topLeading) {
                ForEach([0, 10, 20, 30, 40, 50, 60], id: \.self) { minute in
                    Text("\(minute)")
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                        .offset(x: CGFloat(minute) / 60 * trackWidth - (minute == 0 ? 0 : 5))
                }
            }
            .frame(width: trackWidth, height: height, alignment: .topLeading)
        }
    }

    private func gridBody(trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    HStack(spacing: 0) {
                        Text("\(hour)")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth, alignment: .center)
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(Color(.systemGray6))
                            gridLines(trackWidth: trackWidth)
                        }
                        .frame(width: trackWidth)
                    }
                    .frame(height: hourHeight)
                    .overlay(Divider(), alignment: .bottom)
                }
            }
            .contentShape(Rectangle())
            .gesture(selectGesture(trackWidth: trackWidth, hourHeight: hourHeight))

            HStack(spacing: 0) {
                Text("24")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .frame(width: labelWidth, alignment: .center)
                Divider().frame(width: trackWidth)
            }
            .frame(height: 12)
            .offset(y: hourHeight * 24)
            .allowsHitTesting(false)

            BlockTrack(
                blocks: blocks(),
                hourHeight: hourHeight,
                trackWidth: trackWidth,
                baseX: labelWidth,
                granularity: granularity,
                spaceName: spaceName,
                blocksInteractive: mode == .viewMove || mode == .link,
                minuteAt: { point in absMinute(at: point, trackWidth: trackWidth, hourHeight: hourHeight) },
                onTap: { id in
                    selection = nil
                    if let tapped = dayEntries.first(where: { $0.id == id }) {
                        if mode == .link {
                            selectedEntryID = selectedEntryID == id ? nil : id
                            return
                        }
                        withAnimation(.easeInOut(duration: 0.15)) {
                            sheetEntry = (sheetEntry?.id == id) ? nil : tapped
                        }
                    } else {
                        sheetEntry = nil
                    }
                },
                // A double tap is the fast path for adding a note. BlockTrack
                // delays the single tap, so the detail sheet stays closed.
                onDoubleTap: { id in
                    guard let entry = dayEntries.first(where: { $0.id == id }) else { return }
                    selection = nil
                    openNotes(for: entry)
                },
                onCommit: { id, startMin, endMin in
                    guard let entry = dayEntries.first(where: { $0.id == id }) else { return }
                    let dayStart = Calendar.current.startOfDay(for: day)
                    let clampedEnd = isToday ? min(endMin, nowMinuteOfDay()) : endMin
                    guard clampedEnd > startMin else { return }
                    entry.startTs = dayStart.addingTimeInterval(Double(startMin) * 60)
                    entry.endTs = dayStart.addingTimeInterval(Double(clampedEnd) * 60)
                    WidgetRefresher.saveAndSyncActualTime(context)
                }
            )

            if isToday {
                nowIndicator(trackWidth: trackWidth, hourHeight: hourHeight, date: nowTick)
                    .allowsHitTesting(false)
                    .zIndex(15)
            }

            if let selection {
                selectionOverlay(selection, trackWidth: trackWidth, hourHeight: hourHeight)
            }

        }
        .frame(height: hourHeight * 24 + 12)
        .coordinateSpace(name: spaceName)
        .sheet(isPresented: Binding(
            get: { sheetEntry != nil },
            set: { if !$0 { sheetEntry = nil } }
        )) {
            if let entry = sheetEntry {
                ScrollView {
                    // A root sheet cannot present over this detail sheet;
                    // make the detail the local presenter for its note field.
                    NoteEditHost {
                        EntryEditorCard(entry: entry) { sheetEntry = nil }
                            .padding(.bottom, 12)
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
    }

    // Detail editor moved to a bottom sheet — see gridBody's .sheet modifier.

    private func openNotes(for entry: TimeEntry) {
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
    }


    private func gridLines(trackWidth: CGFloat) -> some View {
        let step = max(granularity, 5)
        let count = 60 / step
        return ForEach(1..<max(count, 1), id: \.self) { i in
            Rectangle()
                .fill(Color(.systemGray4).opacity(0.5))
                .frame(width: 0.5)
                .offset(x: CGFloat(i * step) / 60 * trackWidth)
        }
    }

    private func selectionOverlay(_ sel: (startMin: Int, endMin: Int), trackWidth: CGFloat, hourHeight: CGFloat) -> some View {
        let segs = minutesToSegments(startMin: sel.startMin, endMin: sel.endMin)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                    .background(RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.18)))
                    .frame(width: max(2, seg.widthFrac * trackWidth), height: max(3, hourHeight - 2))
                    .offset(x: labelWidth + seg.leftFrac * trackWidth, y: CGFloat(seg.hour) * hourHeight + 1)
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
                        x: max(0, labelWidth + first.leftFrac * trackWidth - 8),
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
                    let selectedEntry = dayEntries.first(where: { $0.id == selectedEntryID })
                    let isSelectedEntryCategory = mode == .link && selectedEntry?.category?.id == category.id
                    Button {
                        assignSelection(to: category)
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            Text(category.name)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.65)
                                .frame(maxWidth: .infinity)
                                .frame(height: fillHeight)
                                .background(Color(hex: category.colorHex))
                                .foregroundStyle(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                            if isSelectedEntryCategory {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(.white)
                                    .padding(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Coordinate mapping

    private func absMinute(at point: CGPoint, trackWidth: CGFloat, hourHeight: CGFloat) -> Int {
        var hour = Int(point.y / hourHeight)
        hour = max(0, min(23, hour))
        var frac = (point.x - labelWidth) / trackWidth
        frac = max(0, min(1, frac))
        return hour * 60 + Int(frac * 60)
    }

    private func minuteIsOnExistingBlock(_ minute: Int) -> Bool {
        blocks().contains { minute >= $0.startMin && minute < $0.endMin }
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    private func rangeText(_ start: Date, _ end: Date) -> String {
        "\(start.formatted(.dateTime.hour().minute())) – \(end.formatted(.dateTime.hour().minute()))"
    }

    // MARK: - Gestures

    private func selectGesture(trackWidth: CGFloat, hourHeight: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let rawAnchor = absMinute(at: value.startLocation, trackWidth: trackWidth, hourHeight: hourHeight)
                if dragAnchorMin == nil {
                    // In View/Move mode, starting atop a block belongs to that
                    // block's own move/resize gesture. In Record mode, blocks
                    // are inert, so a selection can start anywhere, including
                    // right on top of an existing block, to support overwrite.
                    if mode == .viewMove || mode == .link {
                        guard !minuteIsOnExistingBlock(rawAnchor) else { return }
                    }
                    var snapped = GranularitySnapping.snap(minute: rawAnchor, granularity: granularity)
                    if isToday { snapped = min(snapped, nowMinuteOfDay()) }
                    dragAnchorMin = snapped
                }
                guard let anchor = dragAnchorMin else { return }
                var current = GranularitySnapping.snap(
                    minute: absMinute(at: value.location, trackWidth: trackWidth, hourHeight: hourHeight),
                    granularity: granularity
                )
                if isToday { current = min(current, nowMinuteOfDay()) }
                let s = min(anchor, current)
                let e = max(anchor, current)
                selection = (s, e == s ? min(1440, s + granularity) : e)
            }
            .onEnded { _ in dragAnchorMin = nil }
    }

    private func assignSelection(to category: Category) {
        if mode == .link, let selectedEntryID,
           let entry = dayEntries.first(where: { $0.id == selectedEntryID }) {
            entry.category = category
            try? context.save()
            WidgetRefresher.refreshAll(context: context)
            self.selectedEntryID = nil
            return
        }
        guard let sel = selection else {
            switchCurrentTracking(to: category)
            return
        }
        let dayStart = Calendar.current.startOfDay(for: day)
        let startTs = dayStart.addingTimeInterval(Double(sel.startMin) * 60)
        var endTs = dayStart.addingTimeInterval(Double(sel.endMin) * 60)
        if isToday { endTs = min(endTs, .now) }
        guard endTs > startTs else { selection = nil; return }

        if mode == .record {
            // Record mode is the fast "draw what happened" workflow: overwrite
            // unconditionally, no confirmation.
            LogAssignment.commit(category: category, startTs: startTs, endTs: endTs, in: context)
            selection = nil
            return
        }

        let overlapping = LogAssignment.overlappingEntries(startTs: startTs, endTs: endTs, in: context)
        if overlapping.isEmpty {
            LogAssignment.commit(category: category, startTs: startTs, endTs: endTs, in: context)
            selection = nil
        } else {
            pendingOverwrite = PendingOverwrite(category: category, startTs: startTs, endTs: endTs, overlapping: overlapping)
        }
    }

    private func switchCurrentTracking(to category: Category) {
        let now = Date.now
        TrackingService.start(
            category: category,
            in: context,
            now: now,
            onPreviousEntryEnded: WidgetRefresher.reloadGoalAndMedalWidgets
        )
        AppGroup.markDataChanged()
        Task { @MainActor in
            await WidgetRefresher.refreshAllAwaitingActivityUpdate(
                context: context,
                now: now,
                forceGoalReminders: true
            )
        }
    }

    // MARK: - Helpers

    private var isToday: Bool {
        Calendar.current.isDateInToday(day)
    }

    private func nowMinuteOfDay(at date: Date = .now) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }

    private func nowIndicator(trackWidth: CGFloat, hourHeight: CGFloat, date: Date) -> some View {
        let minute = nowMinuteOfDay(at: date)
        let hour = minute / 60
        let frac = CGFloat(minute % 60) / 60.0
        let y = CGFloat(hour) * hourHeight
        let x = labelWidth + frac * trackWidth
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(Color.red.opacity(0.7))
                .frame(width: 1.5, height: hourHeight)
                .offset(x: x - 0.75, y: y)
            Circle()
                .fill(Color.red)
                .frame(width: 7, height: 7)
                .offset(x: x - 3.5, y: y - 3.5)
            Group {
                if isActive {
                    SwiftUI.TimelineView(.periodic(from: date, by: 1)) { timeline in
                        Text(timeline.date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)))
                            .font(.system(size: 7, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                    }
                } else {
                    Text(date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.system(size: 7, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(Color.red, in: Capsule())
                }
            }
            .offset(x: x + 4, y: y - 4)
        }
    }
}
