import SwiftUI
import SwiftData

struct TimelineWeekView: View {
    let selectedDay: Date
    @Query private var allEntries: [TimeEntry]

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay)
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 4) {
                ForEach(weekDays, id: \.self) { day in
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.day())).font(.caption2)
                        ForEach(entries(for: day)) { entry in
                            Rectangle()
                                .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
                                .frame(height: max(4, (entry.endTs ?? .now).timeIntervalSince(entry.startTs) / 60))
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func entries(for day: Date) -> [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }
}
