import SwiftUI
import SwiftData

struct TimelineListView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @State private var editingEntry: TimeEntry?
    @State private var now = Date.now

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var rows: [DayGapOrEntry] {
        DayEntries.rows(for: day, entries: allEntries, now: now)
    }

    var body: some View {
        List {
            ForEach(rows) { row in
                switch row {
                case .gap(let start, let end):
                    Button {
                        let entry = TimeEntry(category: categories.first, startTs: start, endTs: end, notes: "")
                        context.insert(entry)
                        try? context.save()
                        editingEntry = entry
                    } label: {
                        Text("未记录 · \(TimeFormatting.fmtDur(end.timeIntervalSince(start) * 1000))")
                            .foregroundStyle(.secondary)
                    }
                case .entry(let entry):
                    Button { editingEntry = entry } label: {
                        HStack {
                            Circle().fill(Color(hex: entry.category?.colorHex ?? "#8B8F97")).frame(width: 8, height: 8)
                            VStack(alignment: .leading) {
                                Text(entry.category?.name ?? "未分类")
                                if !entry.notes.isEmpty {
                                    Text(entry.notes).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Text(TimeFormatting.fmtClock((entry.endTs ?? now).timeIntervalSince(entry.startTs) * 1000))
                                .monospacedDigit()
                        }
                    }
                }
            }

            if TrackingService.runningEntry(in: context) != nil {
                Button("■ 完成本项，记录下一项") {
                    TrackingService.stop(in: context)
                    WidgetRefresher.refreshAll(context: context)
                }
            } else {
                Section("点击下方分类，开始不间断记录") {
                    ForEach(categories) { category in
                        Button(category.name) {
                            TrackingService.start(category: category, in: context)
                            WidgetRefresher.refreshAll(context: context)
                        }
                        .tint(Color(hex: category.colorHex))
                    }
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
        .onReceive(ticker) { date in now = date }
    }
}
