import SwiftUI
import SwiftData

struct TimelineWeekView: View {
    let selectedDay: Date
    @Query private var allEntries: [TimeEntry]
    @State private var editingEntry: TimeEntry?

    private let hourHeight: CGFloat = 28
    private let labelWidth: CGFloat = 20

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay)
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Color.clear.frame(height: 20)
                    ForEach(0..<24, id: \.self) { hour in
                        Text("\(hour)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .frame(width: labelWidth, height: hourHeight, alignment: .trailing)
                    }
                }

                ForEach(weekDays, id: \.self) { day in
                    VStack(spacing: 0) {
                        Text(day.formatted(.dateTime.day()))
                            .font(.caption2)
                            .fontWeight(Calendar.current.isDate(day, inSameDayAs: selectedDay) ? .bold : .regular)
                            .frame(height: 20)

                        ZStack(alignment: .topLeading) {
                            VStack(spacing: 0) {
                                ForEach(0..<24, id: \.self) { _ in
                                    Divider().frame(height: hourHeight)
                                }
                            }
                            .frame(maxWidth: .infinity)

                            ForEach(entries(for: day)) { entry in
                                blockView(for: entry, day: day)
                            }
                        }
                        .frame(height: hourHeight * 24)
                    }
                    .frame(maxWidth: .infinity)
                }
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

    private func blockView(for entry: TimeEntry, day: Date) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let (startMin, endMin) = minute(forEntry: entry, dayStart: dayStart)
        return Rectangle()
            .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
            .frame(height: max(3, yOffset(forMinute: endMin) - yOffset(forMinute: startMin)))
            .overlay(
                Text(entry.category?.name ?? "")
                    .font(.system(size: 7))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 1),
                alignment: .topLeading
            )
            .offset(y: yOffset(forMinute: startMin))
            .frame(maxWidth: .infinity, alignment: .leading)
            .onTapGesture { editingEntry = entry }
    }

    private func entries(for day: Date) -> [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }
}
