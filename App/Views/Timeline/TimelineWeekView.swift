import SwiftUI
import SwiftData

struct TimelineWeekView: View {
    @Binding var selectedDay: Date
    @Query private var allEntries: [TimeEntry]
    @State private var selectedEntryID: UUID?

    private let labelWidth: CGFloat = 20
    private static let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]

    init(selectedDay: Binding<Date>) {
        _selectedDay = selectedDay
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: selectedDay.wrappedValue)
        let weekday = calendar.component(.weekday, from: day)
        let mondayOffset = (weekday + 5) % 7
        let weekStart = calendar.date(byAdding: .day, value: -mondayOffset, to: day) ?? day
        let lower = calendar.date(byAdding: .day, value: -1, to: weekStart) ?? weekStart
        let upper = calendar.date(byAdding: .day, value: 8, to: weekStart) ?? weekStart.addingTimeInterval(8 * 86_400)
        _allEntries = Query(
            filter: #Predicate<TimeEntry> { $0.startTs >= lower && $0.startTs < upper },
            sort: [SortDescriptor(\.startTs)]
        )
    }

    private var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay)
        let mondayOffset = (weekday + 5) % 7
        guard let monday = calendar.date(byAdding: .day, value: -mondayOffset, to: calendar.startOfDay(for: selectedDay)) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    var body: some View {
        GeometryReader { geo in
            let spacing: CGFloat = 2
            let horizontalPadding: CGFloat = 4
            let headerHeight: CGFloat = 28
            let midnightHeight: CGFloat = 12
            let gridHeight = max(96, geo.size.height - headerHeight - midnightHeight)
            let hourHeight = gridHeight / 24
            let columnWidth = max(
                1,
                (geo.size.width - horizontalPadding * 2 - labelWidth - spacing * 7) / 7
            )

            VStack(spacing: 0) {
                HStack(spacing: spacing) {
                    Color.clear.frame(width: labelWidth, height: 1)
                    ForEach(Array(weekDays.enumerated()), id: \.element) { index, dayDate in
                        let isSelected = Calendar.current.isDate(dayDate, inSameDayAs: selectedDay)
                        Button {
                            selectedDay = dayDate
                        } label: {
                            Text("\(Self.weekdayNames[index]) \(Calendar.current.component(.day, from: dayDate))")
                                .font(.system(size: 10, weight: isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? .white : .primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                                .frame(width: columnWidth)
                                .padding(.vertical, 4)
                                .background(isSelected ? Color.accentColor : Color(.systemGray6))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(height: headerHeight)

                HStack(alignment: .top, spacing: spacing) {
                    VStack(spacing: 0) {
                        ForEach(0..<24, id: \.self) { hour in
                            Text("\(hour)")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .frame(width: labelWidth, height: hourHeight, alignment: .topTrailing)
                        }
                    }

                    ForEach(Array(weekDays.enumerated()), id: \.element) { index, dayDate in
                        dayColumn(
                            for: dayDate,
                            index: index,
                            columnWidth: columnWidth,
                            hourHeight: hourHeight
                        )
                        .frame(width: columnWidth)
                    }
                }
                .frame(height: gridHeight)

                HStack(spacing: spacing) {
                    Text("24")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .frame(width: labelWidth, alignment: .trailing)
                    Divider()
                }
                .frame(height: midnightHeight)
            }
            .padding(.horizontal, horizontalPadding)
        }
        .safeAreaInset(edge: .bottom) {
            if let selectedEntry = selectedEntry {
                bottomEditor(for: selectedEntry)
            }
        }
        .onChange(of: selectedDay) {
            selectedEntryID = nil
        }
    }

    private var selectedEntry: TimeEntry? {
        allEntries.first { $0.id == selectedEntryID }
    }

    private func dayColumn(
        for dayDate: Date,
        index: Int,
        columnWidth: CGFloat,
        hourHeight: CGFloat
    ) -> some View {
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
                blockView(for: entry, day: dayDate, hourHeight: hourHeight)
            }

        }
        .frame(maxWidth: .infinity)
        .frame(height: hourHeight * 24)
        .background(
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(Color.clear, lineWidth: 0)
        )
    }

    private func yOffset(forMinute minute: Int, hourHeight: CGFloat) -> CGFloat {
        CGFloat(minute) / 60 * hourHeight
    }

    private func blockView(for entry: TimeEntry, day: Date, hourHeight: CGFloat) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let startMin = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
        let endMin = min(1440, Int((entry.endTs ?? .now).timeIntervalSince(dayStart) / 60))
        let height = max(
            3,
            yOffset(forMinute: endMin, hourHeight: hourHeight) -
                yOffset(forMinute: startMin, hourHeight: hourHeight)
        )
        let duration = TimeFormatting.fmtDur(Double(max(0, endMin - startMin)) * 60_000)
        let details = "\(entry.category?.name ?? "未分类")\n\(minuteToHHMM(startMin))–\(minuteToHHMM(endMin))\n\(duration)"

        return RoundedRectangle(cornerRadius: 2)
            .fill(Color(hex: entry.category?.colorHex ?? "#8B8F97"))
            .frame(height: height)
            .overlay(alignment: .topLeading) {
                if height >= 8 {
                    Text(details)
                        .font(.system(size: 7, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .minimumScaleFactor(0.65)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 2)
                        .padding(.top, 1)
                }
            }
            .offset(y: yOffset(forMinute: startMin, hourHeight: hourHeight))
            .frame(maxWidth: .infinity)
            .onTapGesture {
                selectedEntryID = selectedEntryID == entry.id ? nil : entry.id
            }
            .zIndex(selectedEntryID == entry.id ? 20 : 0)
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        if minute >= 1440 { return "24:00" }
        return String(format: "%02d:%02d", max(0, minute) / 60, max(0, minute) % 60)
    }

    private func bottomEditor(for entry: TimeEntry) -> some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color(.tertiaryLabel))
                .frame(width: 34, height: 4)

            HStack {
                Text(entry.category?.name ?? "未分类")
                    .font(.caption.bold())
                Spacer()
                Button {
                    selectedEntryID = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            EntryEditorCard(entry: entry) {
                selectedEntryID = nil
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(.bar)
    }

    private func entries(for day: Date) -> [TimeEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return allEntries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }
}
