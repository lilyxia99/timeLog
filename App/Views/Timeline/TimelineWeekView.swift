import SwiftUI
import SwiftData

struct TimelineWeekView: View {
    @Binding var selectedDay: Date
    @Query private var allEntries: [TimeEntry]
    @State private var editingEntry: TimeEntry?

    private let hourHeight: CGFloat = 34
    private let labelWidth: CGFloat = 20
    private static let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay)
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Day-chip header row (tappable to switch selected day)
            HStack(spacing: 2) {
                Color.clear.frame(width: labelWidth, height: 1)
                ForEach(Array(weekDays.enumerated()), id: \.element) { index, dayDate in
                    let isSelected = Calendar.current.isDate(dayDate, inSameDayAs: selectedDay)
                    Button {
                        selectedDay = dayDate
                    } label: {
                        Text("\(Self.weekdayNames[index]) \(Calendar.current.component(.day, from: dayDate))")
                            .font(.system(size: 10, weight: isSelected ? .bold : .regular))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(isSelected ? Color.accentColor.opacity(0.25) : Color.clear)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)

            ScrollView {
                HStack(alignment: .top, spacing: 2) {
                    // Hour axis
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text("\(hour)")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .frame(width: labelWidth, height: hourHeight, alignment: .topTrailing)
                        }
                    }

                    ForEach(weekDays, id: \.self) { dayDate in
                        dayColumn(for: dayDate)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .sheet(item: $editingEntry) { entry in
            EntryEditSheet(entry: entry)
        }
    }

    private func dayColumn(for dayDate: Date) -> some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                ForEach(0..<24, id: \.self) { _ in
                    Rectangle()
                        .fill(Color(.systemGray6))
                        .frame(height: hourHeight)
                        .overlay(Divider(), alignment: .top)
                }
            }

            ForEach(entries(for: dayDate)) { entry in
                blockView(for: entry, day: dayDate)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: hourHeight * 24)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private func yOffset(forMinute minute: Int) -> CGFloat {
        CGFloat(minute) / 60 * hourHeight
    }

    private func blockView(for entry: TimeEntry, day: Date) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let startMin = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
        let endMin = min(1440, Int((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60))
        let height = max(3, yOffset(forMinute: endMin) - yOffset(forMinute: startMin))

        return RoundedRectangle(cornerRadius: 2)
            .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                if height >= 10 {
                    Text(entry.category?.name ?? "")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 2)
                        .padding(.top, 1)
                }
            }
            .offset(y: yOffset(forMinute: startMin))
            .frame(maxWidth: .infinity)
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
