import SwiftUI

struct WeekStripView: View {
    @Binding var selectedDay: Date

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay) // 1 = Sunday
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        HStack {
            Button("‹") { selectedDay = Calendar.current.date(byAdding: .day, value: -7, to: selectedDay) ?? selectedDay }
            ForEach(weekDays, id: \.self) { day in
                Button {
                    selectedDay = day
                } label: {
                    VStack(spacing: 2) {
                        Text(day.formatted(.dateTime.weekday(.narrow)))
                            .font(.caption2)
                        Text(day.formatted(.dateTime.day()))
                            .font(.caption)
                            .fontWeight(Calendar.current.isDate(day, inSameDayAs: selectedDay) ? .bold : .regular)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            Button("›") { selectedDay = Calendar.current.date(byAdding: .day, value: 7, to: selectedDay) ?? selectedDay }
        }
    }
}
