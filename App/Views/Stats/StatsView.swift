import SwiftUI
import SwiftData

private enum StatsMode {
    case pie, waterfall

    var next: StatsMode { self == .pie ? .waterfall : .pie }
}

struct StatsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]

    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: StatsMode = .pie
    @State private var sortAscending = true
    @State private var editingEntry: TimeEntry?

    /// Hidden category ids, persisted across launches as comma-joined UUID strings.
    @AppStorage("statsHiddenCategories") private var hiddenCSV: String = ""

    private static let remainingColorHex = "#8B8F97"

    private var hiddenIDs: Set<UUID> {
        Set(hiddenCSV.split(separator: ",").compactMap { UUID(uuidString: String($0)) })
    }

    private func toggleHidden(_ id: UUID) {
        var ids = hiddenIDs
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        hiddenCSV = ids.map(\.uuidString).joined(separator: ",")
    }

    private var totals: [UUID: Double] {
        DayStats.totals(for: selectedDay, entries: allEntries)
    }

    private var remainingMs: Double {
        max(0, 86_400_000 - totals.values.reduce(0, +))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStripView(selectedDay: $selectedDay)
                    .padding(.horizontal)

                switch mode {
                case .pie:
                    pieBody
                case .waterfall:
                    waterfallBody
                }
            }
            .navigationTitle("统计")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("今天") { selectedDay = Calendar.current.startOfDay(for: .now) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        mode = mode.next
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
    }

    // MARK: - Pie

    private struct Slice {
        let color: Color
        let value: Double
    }

    private var slices: [Slice] {
        var result: [Slice] = categories.compactMap { category in
            guard !hiddenIDs.contains(category.id), let ms = totals[category.id], ms > 0 else { return nil }
            return Slice(color: Color(hex: category.colorHex), value: ms)
        }
        result.append(Slice(color: Color(hex: Self.remainingColorHex), value: remainingMs))
        return result
    }

    private var pieBody: some View {
        ScrollView {
            VStack(spacing: 16) {
                donut
                    .frame(width: 220, height: 220)
                    .padding(.top, 12)

                VStack(spacing: 0) {
                    ForEach(categories) { category in
                        legendRow(
                            id: category.id,
                            color: Color(hex: category.colorHex),
                            name: category.name,
                            ms: totals[category.id] ?? 0,
                            hidden: hiddenIDs.contains(category.id),
                            togglable: true
                        )
                    }
                    legendRow(
                        id: nil,
                        color: Color(hex: Self.remainingColorHex),
                        name: "剩余时间",
                        ms: remainingMs,
                        hidden: false,
                        togglable: false
                    )
                }
                .padding(.horizontal)
            }
            .padding(.bottom, 16)
        }
    }

    private var donut: some View {
        let total = max(1, slices.reduce(0) { $0 + $1.value })
        return ZStack {
            Canvas { canvasContext, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let lineWidth: CGFloat = 34
                let radius = min(size.width, size.height) / 2 - lineWidth / 2
                var startAngle = Angle.degrees(-90)
                for slice in slices {
                    let sweep = Angle.degrees(slice.value / total * 360)
                    let endAngle = startAngle + sweep
                    var path = Path()
                    path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
                    canvasContext.stroke(path, with: .color(slice.color), lineWidth: lineWidth)
                    startAngle = endAngle
                }
            }
            VStack(spacing: 2) {
                Text("总时长")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(TimeFormatting.fmtDur(slices.reduce(0) { $0 + $1.value }))
                    .font(.headline)
            }
        }
    }

    private func legendRow(id: UUID?, color: Color, name: String, ms: Double, hidden: Bool, togglable: Bool) -> some View {
        Button {
            if let id, togglable { toggleHidden(id) }
        } label: {
            HStack {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(name)
                    .font(.subheadline)
                Spacer()
                Text(TimeFormatting.fmtDur(ms))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Text(String(format: "%.1f%%", ms / 86_400_000 * 100))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 48, alignment: .trailing)
            }
            .padding(.vertical, 7)
            .opacity(hidden ? 0.35 : 1)
        }
        .buttonStyle(.plain)
        .disabled(!togglable)
        .overlay(Divider(), alignment: .bottom)
    }

    // MARK: - Waterfall

    private var dayNotedEntries: [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: selectedDay)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let entries = allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart && !$0.notes.isEmpty }
            .sorted { $0.startTs < $1.startTs }
        return sortAscending ? entries : entries.reversed()
    }

    private func hhmm(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private var waterfallBody: some View {
        VStack(spacing: 0) {
            HStack {
                Text("备注瀑布流")
                    .font(.caption)
                    .foregroundStyle(.secondary)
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
            .padding(.vertical, 6)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(dayNotedEntries) { entry in
                        Button {
                            editingEntry = entry
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
                                    .frame(width: 8, height: 8)
                                    .padding(.top, 4)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(entry.category?.name ?? "未分类")
                                            .font(.caption.bold())
                                        Text("\(hhmm(entry.startTs))–\(entry.endTs.map(hhmm) ?? "现在")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(entry.notes)
                                        .font(.caption)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)
                    }

                    if dayNotedEntries.isEmpty {
                        Text("这一天还没有带备注的记录")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 24)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
        }
    }
}
