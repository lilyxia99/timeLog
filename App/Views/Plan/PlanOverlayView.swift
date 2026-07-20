import SwiftUI
import SwiftData

private enum OverlaySide {
    case plan, actual
}

private struct PendingOverwrite: Identifiable {
    let id = UUID()
    let category: Category
    let startTs: Date
    let endTs: Date
    let overlapping: [TimeEntry]
}

/// Left half = plan track, right half = actual (timeline) track, hour labels between.
/// Drag on either side selects a range; the palette commits it to that side.
struct PlanOverlayView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @Query private var allPlans: [PlanEntry]

    @State private var granularity: Int = 15
    @State private var selection: (side: OverlaySide, startMin: Int, endMin: Int)?
    @State private var dragAnchor: (side: OverlaySide, minute: Int)?
    @State private var editingEntry: TimeEntry?
    @State private var editingPlan: PlanEntry?
    @State private var pendingOverwrite: PendingOverwrite?

    private let hourHeight: CGFloat = 26
    private let labelWidth: CGFloat = 22
    private let granularityPresets = [5, 10, 15, 20, 30, 60]

    private var dayEntries: [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }

    private var dayPlans: [PlanEntry] {
        allPlans.filter { PlanRecurrence.occurs($0, on: day) }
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
                let paletteWidth: CGFloat = 64
                let spacing: CGFloat = 6
                let bodyWidth = max(0, geo.size.width - paletteWidth - spacing - 16)
                let trackWidth = max(1, (bodyWidth - labelWidth) / 2)

                VStack(spacing: 2) {
                    HStack(spacing: 0) {
                        Text("计划").font(.caption2).foregroundStyle(.secondary).frame(width: trackWidth)
                        Color.clear.frame(width: labelWidth, height: 1)
                        Text("实际").font(.caption2).foregroundStyle(.secondary).frame(width: trackWidth)
                        Spacer()
                    }

                    HStack(alignment: .top, spacing: spacing) {
                        ScrollView {
                            overlayBody(trackWidth: trackWidth)
                        }
                        .frame(width: bodyWidth)

                        paletteColumn
                            .frame(width: paletteWidth)
                    }
                }
                .padding(.horizontal, 8)
            }

            Text("左侧为计划 · 右侧为实际使用时间，均可拖动新建、点击编辑")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
        }
        .onChange(of: day) { selection = nil }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
        .sheet(item: $editingPlan) { plan in
            NavigationStack {
                ScrollView {
                    PlanEditorForm(plan: plan) {
                        context.delete(plan)
                        try? context.save()
                        editingPlan = nil
                    }
                    .padding()
                }
                .navigationTitle("编辑计划")
                .navigationBarTitleDisplayMode(.inline)
            }
            .presentationDetents([.medium])
        }
        .sheet(item: $pendingOverwrite) { pending in
            ConfirmOverwriteSheet(
                categoryName: pending.category.name,
                rangeText: "\(pending.startTs.formatted(.dateTime.hour().minute())) – \(pending.endTs.formatted(.dateTime.hour().minute()))",
                items: pending.overlapping,
                onCancel: { pendingOverwrite = nil; selection = nil },
                onConfirm: {
                    LogAssignment.commit(category: pending.category, startTs: pending.startTs, endTs: pending.endTs, in: context)
                    pendingOverwrite = nil
                    selection = nil
                }
            )
        }
    }

    // MARK: - Body

    private func overlayBody(trackWidth: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { hour in
                    HStack(spacing: 0) {
                        Rectangle().fill(Color(.systemGray6)).frame(width: trackWidth)
                        Text("\(hour)")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth)
                        Rectangle().fill(Color(.systemGray6)).frame(width: trackWidth)
                    }
                    .frame(height: hourHeight)
                    .overlay(Divider(), alignment: .bottom)
                }
            }

            ForEach(dayPlans) { plan in
                planSegments(for: plan, trackWidth: trackWidth)
            }
            ForEach(dayEntries) { entry in
                actualSegments(for: entry, trackWidth: trackWidth)
            }

            if let sel = selection {
                selectionSegments(sel, trackWidth: trackWidth)
            }
        }
        .frame(height: hourHeight * 24)
        .contentShape(Rectangle())
        .gesture(dragGesture(trackWidth: trackWidth))
    }

    private func trackX(for side: OverlaySide, trackWidth: CGFloat) -> CGFloat {
        side == .plan ? 0 : trackWidth + labelWidth
    }

    private func planSegments(for plan: PlanEntry, trackWidth: CGFloat) -> some View {
        let color = Color(hex: plan.category?.colorHex ?? "#8B8F97")
        let name = plan.category?.name ?? ""
        return ForEach(Array(minutesToSegments(startMin: plan.startMin, endMin: plan.endMin).enumerated()), id: \.offset) { _, seg in
            segmentBlock(seg, color: color, name: name, dimmed: plan.done, trackWidth: trackWidth, baseX: trackX(for: .plan, trackWidth: trackWidth))
                .onTapGesture { editingPlan = plan }
        }
    }

    private func actualSegments(for entry: TimeEntry, trackWidth: CGFloat) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let startMin = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
        let endMin = min(1440, Int(((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60).rounded(.up)))
        let color = Color(hex: entry.category?.colorHex ?? "#8B8F97")
        let name = entry.category?.name ?? ""
        return ForEach(Array(minutesToSegments(startMin: startMin, endMin: endMin).enumerated()), id: \.offset) { _, seg in
            segmentBlock(seg, color: color, name: name, dimmed: false, trackWidth: trackWidth, baseX: trackX(for: .actual, trackWidth: trackWidth))
                .onTapGesture { editingEntry = entry }
        }
    }

    private func segmentBlock(_ seg: HourSegment, color: Color, name: String, dimmed: Bool, trackWidth: CGFloat, baseX: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(color.opacity(dimmed ? 0.45 : 1))
            .overlay(alignment: .leading) {
                if seg.widthFrac > 0.3 {
                    Text(name)
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.leading, 2)
                }
            }
            .frame(width: seg.widthFrac * trackWidth, height: hourHeight - 3)
            .offset(x: baseX + seg.leftFrac * trackWidth, y: CGFloat(seg.hour) * hourHeight + 1.5)
    }

    private func selectionSegments(_ sel: (side: OverlaySide, startMin: Int, endMin: Int), trackWidth: CGFloat) -> some View {
        let segs = minutesToSegments(startMin: sel.startMin, endMin: sel.endMin)
        let baseX = trackX(for: sel.side, trackWidth: trackWidth)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(segs.enumerated()), id: \.offset) { _, seg in
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [4]))
                    .background(RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.18)))
                    .frame(width: seg.widthFrac * trackWidth, height: hourHeight - 3)
                    .offset(x: baseX + seg.leftFrac * trackWidth, y: CGFloat(seg.hour) * hourHeight + 1.5)
            }
            if let first = segs.first {
                Text("\(minuteToHHMM(sel.startMin)) – \(minuteToHHMM(sel.endMin))")
                    .font(.caption2)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .offset(x: max(0, baseX + first.leftFrac * trackWidth - 10), y: max(0, CGFloat(first.hour) * hourHeight - 18))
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
                            .minimumScaleFactor(0.6)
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

    // MARK: - Coordinate mapping (mirrors source pxToOverlayMinute)

    private func hit(at point: CGPoint, trackWidth: CGFloat) -> (side: OverlaySide, minute: Int) {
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

    private func minuteIsOnBlock(_ minute: Int, side: OverlaySide) -> Bool {
        switch side {
        case .plan:
            return dayPlans.contains { minute >= $0.startMin && minute < $0.endMin }
        case .actual:
            let dayStart = Calendar.current.startOfDay(for: day)
            return dayEntries.contains { entry in
                let s = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
                let e = min(1440, Int((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60))
                return minute >= s && minute < e
            }
        }
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    // MARK: - Gestures

    private func dragGesture(trackWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragAnchor == nil {
                    let start = hit(at: value.startLocation, trackWidth: trackWidth)
                    guard !minuteIsOnBlock(start.minute, side: start.side) else { return }
                    dragAnchor = (start.side, GranularitySnapping.snap(minute: start.minute, granularity: granularity))
                }
                guard let anchor = dragAnchor else { return }
                let current = GranularitySnapping.snap(
                    minute: hit(at: value.location, trackWidth: trackWidth).minute,
                    granularity: granularity
                )
                let s = min(anchor.minute, current)
                let e = max(anchor.minute, current)
                selection = (anchor.side, s, e == s ? min(1440, s + granularity) : e)
            }
            .onEnded { _ in dragAnchor = nil }
    }

    // MARK: - Actions

    private func assignSelection(to category: Category) {
        guard let sel = selection else { return }
        switch sel.side {
        case .plan:
            let plan = PlanEntry(
                category: category,
                date: Calendar.current.startOfDay(for: day),
                startMin: sel.startMin,
                endMin: sel.endMin
            )
            context.insert(plan)
            try? context.save()
            selection = nil
        case .actual:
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
}
