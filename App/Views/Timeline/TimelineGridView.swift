import SwiftUI
import SwiftData

private struct PendingOverwrite: Identifiable {
    let id = UUID()
    let category: Category
    let startTs: Date
    let endTs: Date
    let overlapping: [TimeEntry]
}

struct TimelineGridView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]

    @State private var granularity: Int = 15
    @State private var selection: (startMin: Int, endMin: Int)?
    @State private var pendingOverwrite: PendingOverwrite?
    @State private var editingEntry: TimeEntry?

    private let hourHeight: CGFloat = 44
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
                let gridWidth = max(0, geo.size.width - paletteWidth - spacing)

                HStack(alignment: .top, spacing: spacing) {
                    ScrollView {
                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                ForEach(0..<24, id: \.self) { hour in
                                    HStack {
                                        Text("\(hour)").font(.caption2).frame(width: 24, alignment: .trailing)
                                        Divider()
                                    }
                                    .frame(height: hourHeight)
                                }
                            }
                            .frame(width: gridWidth)

                            ForEach(dayEntries) { entry in
                                blockView(for: entry, trackWidth: gridWidth - 32)
                            }

                            if let selection {
                                selectionOverlay(selection, trackWidth: gridWidth - 32)
                            }
                        }
                        .frame(width: gridWidth)
                        .contentShape(Rectangle())
                        .gesture(dragGesture)
                        .simultaneousGesture(tapGesture)
                    }
                    .frame(width: gridWidth)

                    paletteColumn
                        .frame(width: paletteWidth)
                }
            }

            Text("拖动空白处创建时间块 · 点击右侧分类记录")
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

    // MARK: - Layout helpers

    private func yOffset(forMinute minute: Int) -> CGFloat {
        CGFloat(minute) / 60 * hourHeight
    }

    private func minute(forEntry entry: TimeEntry, dayStart: Date) -> (start: Int, end: Int) {
        let start = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
        let end = min(1440, Int((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60))
        return (start, end)
    }

    private func minuteIsOnExistingBlock(_ minute: Int) -> Bool {
        let dayStart = Calendar.current.startOfDay(for: day)
        return dayEntries.contains { entry in
            let range = self.minute(forEntry: entry, dayStart: dayStart)
            return minute >= range.start && minute < range.end
        }
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private func rangeText(_ start: Date, _ end: Date) -> String {
        "\(start.formatted(.dateTime.hour().minute())) – \(end.formatted(.dateTime.hour().minute()))"
    }

    // MARK: - Subviews

    private func blockView(for entry: TimeEntry, trackWidth: CGFloat) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let (startMin, endMin) = minute(forEntry: entry, dayStart: dayStart)
        return Rectangle()
            .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
            .frame(width: max(0, trackWidth), height: max(4, yOffset(forMinute: endMin) - yOffset(forMinute: startMin)))
            .overlay(Text(entry.category?.name ?? "").font(.caption2).foregroundStyle(.white).padding(2), alignment: .topLeading)
            .offset(x: 32, y: yOffset(forMinute: startMin))
            .onTapGesture { editingEntry = entry }
    }

    private func selectionOverlay(_ sel: (startMin: Int, endMin: Int), trackWidth: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 2)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [4]))
                .background(Color.accentColor.opacity(0.15))
                .frame(width: max(0, trackWidth), height: max(4, yOffset(forMinute: sel.endMin) - yOffset(forMinute: sel.startMin)))
                .offset(x: 32, y: yOffset(forMinute: sel.startMin))

            Text("\(minuteToHHMM(sel.startMin)) – \(minuteToHHMM(sel.endMin))")
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor)
                .foregroundStyle(.white)
                .clipShape(Capsule())
                .offset(x: 32, y: max(0, yOffset(forMinute: sel.startMin) - 20))
        }
    }

    private var paletteColumn: some View {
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
        .frame(width: 72)
    }

    // MARK: - Gestures

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let startMinuteRaw = Int(value.startLocation.y / hourHeight * 60)
                guard !minuteIsOnExistingBlock(startMinuteRaw) else { return }
                let startMinute = GranularitySnapping.snap(minute: startMinuteRaw, granularity: granularity)
                let currentMinuteRaw = Int(value.location.y / hourHeight * 60)
                let currentMinute = GranularitySnapping.snap(minute: currentMinuteRaw, granularity: granularity)
                let s = min(startMinute, currentMinute)
                let e = max(startMinute, currentMinute)
                selection = (s, e == s ? min(1440, s + granularity) : e)
            }
    }

    private var tapGesture: some Gesture {
        SpatialTapGesture()
            .onEnded { value in
                let minuteRaw = Int(value.location.y / hourHeight * 60)
                guard !minuteIsOnExistingBlock(minuteRaw) else { return }
                let minute = GranularitySnapping.snap(minute: minuteRaw, granularity: granularity)
                selection = (minute, min(1440, minute + granularity))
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
