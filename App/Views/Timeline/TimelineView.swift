import SwiftUI

private enum TimelineMode: String, CaseIterable {
    case grid, list, week

    var next: TimelineMode {
        switch self {
        case .grid: return .list
        case .list: return .week
        case .week: return .grid
        }
    }

    var iconName: String {
        switch self {
        case .grid: return "list.bullet"
        case .list: return "square.grid.2x2"
        case .week: return "rectangle.split.3x1"
        }
    }
}

struct TimelineView: View {
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: TimelineMode = .grid

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStripView(selectedDay: $selectedDay)
                    .padding(.horizontal)

                switch mode {
                case .grid:
                    TimelineGridView(day: selectedDay)
                case .list:
                    TimelineListView(day: selectedDay)
                case .week:
                    TimelineWeekView(selectedDay: $selectedDay)
                }
            }
            .navigationTitle("时间线")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        mode = mode.next
                    } label: {
                        Image(systemName: mode.iconName)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("今天") { selectedDay = Calendar.current.startOfDay(for: .now) }
                }
            }
        }
    }
}
