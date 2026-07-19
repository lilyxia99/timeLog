import SwiftUI
import SwiftData

struct TimelineListView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @State private var editingEntry: TimeEntry?
    @State private var sortAscending = true
    @State private var now = Date.now

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var rows: [DayGapOrEntry] {
        let base = DayEntries.rows(for: day, entries: allEntries, now: now)
        return sortAscending ? base : base.reversed()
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

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(rows) { row in
                        switch row {
                        case .gap(let start, let end):
                            gapRow(start: start, end: end)
                        case .entry(let entry):
                            entryRow(entry)
                        }
                    }

                    if TrackingService.runningEntry(in: context) != nil {
                        Button {
                            TrackingService.stop(in: context)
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
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
        }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
        .onReceive(ticker) { date in now = date }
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
                try? context.save()
                editingEntry = entry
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
        let isRunning = entry.isRunning
        let durationMs = ((entry.endTs ?? now).timeIntervalSince(entry.startTs)) * 1000
        let catColor = Color(hex: entry.category?.colorHex ?? "#8B8F97")

        return HStack(alignment: .top, spacing: 8) {
            timeColumn(top: hhmm(entry.startTs), bottom: entry.endTs.map(hhmm) ?? "现在")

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
                }
                .contentShape(Rectangle())
                .onTapGesture { editingEntry = entry }

                TextField("点击添加备注…自动保存", text: Binding(
                    get: { entry.notes },
                    set: { entry.notes = $0; try? context.save() }
                ))
                .font(.caption)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.systemGray6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(isRunning ? Color.red : Color.clear, lineWidth: 1)
            )
        }
    }

    private var idleStartChips: some View {
        VStack(spacing: 8) {
            Text("点击下方分类，开始不间断记录")
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                ForEach(categories) { category in
                    Button {
                        TrackingService.start(category: category, in: context)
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
