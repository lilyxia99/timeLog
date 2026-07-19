import SwiftUI
import SwiftData

struct TimelineGridView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]

    @State private var granularity: Int = 15
    @State private var dragStartMinute: Int?
    @State private var dragCurrentMinute: Int?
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
            Picker("精细度", selection: $granularity) {
                ForEach(granularityPresets, id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)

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

                    ForEach(dayEntries) { entry in
                        blockView(for: entry)
                    }

                    if let start = dragStartMinute, let current = dragCurrentMinute {
                        dragPreview(start: start, current: current)
                    }
                }
                .gesture(dragGesture)
            }
        }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
    }

    private func yOffset(forMinute minute: Int) -> CGFloat {
        CGFloat(minute) / 60 * hourHeight
    }

    private func minute(forEntry entry: TimeEntry, dayStart: Date) -> (start: Int, end: Int) {
        let start = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
        let end = min(1440, Int((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60))
        return (start, end)
    }

    private func blockView(for entry: TimeEntry) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let (startMin, endMin) = minute(forEntry: entry, dayStart: dayStart)
        return Rectangle()
            .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
            .frame(height: max(4, yOffset(forMinute: endMin) - yOffset(forMinute: startMin)))
            .overlay(Text(entry.category?.name ?? "").font(.caption2).foregroundStyle(.white).padding(2), alignment: .topLeading)
            .offset(x: 32, y: yOffset(forMinute: startMin))
            .onTapGesture { editingEntry = entry }
    }

    private func dragPreview(start: Int, current: Int) -> some View {
        let startMin = min(start, current)
        let endMin = max(start, current)
        return Rectangle()
            .fill(Color.accentColor.opacity(0.4))
            .frame(height: max(4, yOffset(forMinute: endMin) - yOffset(forMinute: startMin)))
            .offset(x: 32, y: yOffset(forMinute: startMin))
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let minute = Int(value.startLocation.y / hourHeight * 60)
                let currentMinute = Int(value.location.y / hourHeight * 60)
                dragStartMinute = GranularitySnapping.snap(minute: minute, granularity: granularity)
                dragCurrentMinute = GranularitySnapping.snap(minute: currentMinute, granularity: granularity)
            }
            .onEnded { _ in
                guard let start = dragStartMinute, let current = dragCurrentMinute, start != current else {
                    dragStartMinute = nil; dragCurrentMinute = nil
                    return
                }
                let dayStart = Calendar.current.startOfDay(for: day)
                let startMin = min(start, current), endMin = max(start, current)
                let entry = TimeEntry(
                    category: categories.first,
                    startTs: dayStart.addingTimeInterval(Double(startMin) * 60),
                    endTs: dayStart.addingTimeInterval(Double(endMin) * 60),
                    notes: ""
                )
                context.insert(entry)
                try? context.save()
                dragStartMinute = nil
                dragCurrentMinute = nil
                editingEntry = entry
            }
    }
}
