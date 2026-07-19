import SwiftUI
import SwiftData

private struct PendingOverwrite: Identifiable {
    let id = UUID()
    let category: Category
    let startTs: Date
    let endTs: Date
    let overlapping: [TimeEntry]
}

/// One horizontal slice of a minute range inside a single hour row,
/// mirroring the source web app's minutesToSegments().
private struct HourSegment {
    let hour: Int
    let leftFrac: CGFloat   // 0...1 within the hour track
    let widthFrac: CGFloat  // 0...1 within the hour track
    let isFirst: Bool
}

private func minutesToSegments(startMin: Int, endMin: Int) -> [HourSegment] {
    let s = max(0, min(1440, startMin))
    let e = max(0, min(1440, endMin))
    guard e > s else { return [] }
    var segs: [HourSegment] = []
    var hour = s / 60
    let lastHour = min(23, (e + 59) / 60 - 1)
    while hour <= lastHour {
        let hourStart = hour * 60
        let segS = max(s, hourStart)
        let segE = min(e, hourStart + 60)
        if segE > segS {
            segs.append(HourSegment(
                hour: hour,
                leftFrac: CGFloat(segS - hourStart) / 60,
                widthFrac: CGFloat(segE - segS) / 60,
                isFirst: segs.isEmpty
            ))
        }
        hour += 1
    }
    return segs
}

struct TimelineGridView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]

    @State private var granularity: Int = 15
    @State private var selection: (startMin: Int, endMin: Int)?
    @State private var dragAnchorMin: Int?
    @State private var pendingOverwrite: PendingOverwrite?
    @State private var editingEntry: TimeEntry?

    private let hourHeight: CGFloat = 26
    private let labelWidth: CGFloat = 24
    private let granularityPresets = [5, 10, 15, 20, 30, 60]

    private var dayEntries: [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("精细度").font(.caption2).foregroundStyle(.secondary)
                Picker("精细度", selection: $granularity) {
                    ForEach(granularityPresets, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            GeometryReader { geo in
                let paletteWidth: CGFloat = 72
                let spacing: CGFloat = 8
                let gridWidth = max(0, geo.size.width - paletteWidth - spacing - 16)
                let trackWidth = max(1, gridWidth - labelWidth)

                HStack(alignment: .top, spacing: spacing) {
                    VStack(spacing: 0) {
                        minuteAxis(trackWidth: trackWidth)

                        ScrollView {
                            gridBody(trackWidth: trackWidth)
                        }
                    }
                    .frame(width: gridWidth)

                    paletteColumn
                        .frame(width: paletteWidth)
                }
                .padding(.horizontal, 8)
            }

            Text("拖动空白格子选择时间段 · 点击右侧分类记录")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        }
        .onChange(of: day) { selection = nil }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
        .sheet(item: $pendingOverwrite) { pending in
            ConfirmOverwriteSheet(
                categoryName: pending.category.name,
                rangeText: rangeText(pending.startTs, pending.endTs),
                items: pending.overlapping,
                onCancel: {
                    pendingOverwrite = nil
                    selection = nil
                },
                onConfirm: {
                    LogAssignment.commit(category: pending.category, startTs: pending.startTs, endTs: pending.endTs, in: context)
                    pendingOverwrite = nil
                    selection = nil
                }
            )
        }
    }

    // MARK: - Axis

    private func minuteAxis(trackWidth: CGFloat) -> some View {
        HStack(spacing: 0) {
            Color.clear.frame(width: labelWidth, height: 14)
            ZStack(alignment: .topLeading) {
                ForEach([0, 10, 20, 30, 40, 50, 60], id: \.self) { minute in
                    Text("\(minute)")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .offset(x: CGFloat(minute) / 60 * trackWidth - (minute == 0 ? 0 : 6))
                }
            }
            .frame(width: trackWidth, height: 14, alignment: .topLeading)
        }
    }

    // MARK: - Grid body

    private func gridBody(trackWidth: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            // Hour rows: label + empty track with granularity gridlines
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    HStack(spacing: 0) {
                        Text("\(hour)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth, alignment: .center)
                        ZStack(alignment: .topLeading) {
                            Rectangle()
                                .fill(Color(.systemGray6))
                            gridLines(trackWidth: trackWidth)
                        }
                        .frame(width: trackWidth)
                    }
                    .frame(height: hourHeight)
                    .overlay(Divider(), alignment: .bottom)
                }
            }

            // Committed entry segments
            ForEach(dayEntries) { entry in
                entrySegments(for: entry, trackWidth: trackWidth)
            }

            // Selection segments + tooltip
            if let sel = selection {
                selectionSegments(sel, trackWidth: trackWidth)
            }
        }
        .frame(height: hourHeight * 24)
        .contentShape(Rectangle())
        .gesture(dragGesture(trackWidth: trackWidth))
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

    // MARK: - Segments

    private func entrySegments(for entry: TimeEntry, trackWidth: CGFloat) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let startMin = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
        let endMin = min(1440, Int(((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60).rounded(.up)))
        let segs = minutesToSegments(startMin: startMin, endMin: endMin)
        let color = Color(hex: entry.category?.colorHex ?? "#8B8F97")
        let name = entry.category?.name ?? ""

        return ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
            RoundedRectangle(cornerRadius: 3)
                .fill(color)
                .overlay(alignment: .leading) {
                    if seg.widthFrac > 0.18 {
                        Text(name)
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.leading, 3)
                    }
                }
                .frame(width: seg.widthFrac * trackWidth, height: hourHeight - 3)
                .offset(
                    x: labelWidth + seg.leftFrac * trackWidth,
                    y: CGFloat(seg.hour) * hourHeight + 1.5
                )
                .onTapGesture { editingEntry = entry }
        }
    }

    private func selectionSegments(_ sel: (startMin: Int, endMin: Int), trackWidth: CGFloat) -> some View {
        let segs = minutesToSegments(startMin: sel.startMin, endMin: sel.endMin)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.18)))
                    .frame(width: seg.widthFrac * trackWidth, height: hourHeight - 3)
                    .offset(
                        x: labelWidth + seg.leftFrac * trackWidth,
                        y: CGFloat(seg.hour) * hourHeight + 1.5
                    )
            }

            if let first = segs.first {
                Text("\(minuteToHHMM(sel.startMin)) – \(minuteToHHMM(sel.endMin))")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .offset(
                        x: max(0, labelWidth + first.leftFrac * trackWidth - 10),
                        y: max(0, CGFloat(first.hour) * hourHeight - 18)
                    )
            }
        }
    }

    // MARK: - Palette

    private var paletteColumn: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(categories) { category in
                    Button {
                        assignSelection(to: category)
                    } label: {
                        Text(category.name)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .background(Color(hex: category.colorHex))
                            .foregroundStyle(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .opacity(selection == nil ? 0.32 : 1.0)
                    .disabled(selection == nil)
                }
            }
        }
    }

    // MARK: - Coordinate mapping (mirrors source pxToAbsMinute)

    private func absMinute(at point: CGPoint, trackWidth: CGFloat) -> Int {
        var hour = Int(point.y / hourHeight)
        hour = max(0, min(23, hour))
        var frac = (point.x - labelWidth) / trackWidth
        frac = max(0, min(1, frac))
        return hour * 60 + Int(frac * 60)
    }

    private func minuteIsOnExistingBlock(_ minute: Int) -> Bool {
        let dayStart = Calendar.current.startOfDay(for: day)
        return dayEntries.contains { entry in
            let s = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
            let e = min(1440, Int((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60))
            return minute >= s && minute < e
        }
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    private func rangeText(_ start: Date, _ end: Date) -> String {
        "\(start.formatted(.dateTime.hour().minute())) – \(end.formatted(.dateTime.hour().minute()))"
    }

    // MARK: - Gestures

    private func dragGesture(trackWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let rawAnchor = absMinute(at: value.startLocation, trackWidth: trackWidth)
                if dragAnchorMin == nil {
                    // Starting on an existing block: leave it for the block's own tap handler.
                    guard !minuteIsOnExistingBlock(rawAnchor) else { return }
                    dragAnchorMin = GranularitySnapping.snap(minute: rawAnchor, granularity: granularity)
                }
                guard let anchor = dragAnchorMin else { return }
                let current = GranularitySnapping.snap(
                    minute: absMinute(at: value.location, trackWidth: trackWidth),
                    granularity: granularity
                )
                let s = min(anchor, current)
                let e = max(anchor, current)
                selection = (s, e == s ? min(1440, s + granularity) : e)
            }
            .onEnded { _ in
                dragAnchorMin = nil
            }
    }

    // MARK: - Actions

    private func assignSelection(to category: Category) {
        guard let sel = selection else { return }
        let dayStart = Calendar.current.startOfDay(for: day)
        let startTs = dayStart.addingTimeInterval(Double(sel.startMin) * 60)
        let endTs = dayStart.addingTimeInterval(Double(sel.endMin) * 60)
        let overlapping = LogAssignment.overlappingClosedEntries(startTs: startTs, endTs: endTs, in: context)
        if overlapping.isEmpty {
            LogAssignment.commit(category: category, startTs: startTs, endTs: endTs, in: context)
            selection = nil
        } else {
            pendingOverwrite = PendingOverwrite(category: category, startTs: startTs, endTs: endTs, overlapping: overlapping)
        }
    }
}
