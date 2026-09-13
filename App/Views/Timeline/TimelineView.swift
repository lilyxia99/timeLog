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

    var title: String {
        switch self {
        case .grid: return "今日方块"
        case .list: return "流水账"
        case .week: return "不周山"
        }
    }
}

struct TimelineView: View {
    let reselectSignal: Int
    let noteFocusSignal: Int
    let isActive: Bool

    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: TimelineMode = .grid

    init(reselectSignal: Int = 0, noteFocusSignal: Int = 0, isActive: Bool = true) {
        self.reselectSignal = reselectSignal
        self.noteFocusSignal = noteFocusSignal
        self.isActive = isActive
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStripView(selectedDay: $selectedDay)
                    .padding(.horizontal)

                switch mode {
                case .grid:
                    TimelineGridView(day: selectedDay, isActive: isActive)
                case .list:
                    TimelineListView(
                        day: selectedDay,
                        noteFocusSignal: noteFocusSignal,
                        isActive: isActive
                    )
                case .week:
                    TimelineWeekView(selectedDay: $selectedDay)
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        mode = mode.next
                    } label: {
                        Image(systemName: mode.iconName)
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 8) {
                        Button("今天") { selectedDay = Calendar.current.startOfDay(for: .now) }
                        DatePicker("选择日期", selection: $selectedDay, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.compact)
                    }
                }
            }
        }
        .onChange(of: reselectSignal) {
            mode = mode.next
        }
        .onChange(of: noteFocusSignal) {
            // The note editor only exists in the list view.
            selectedDay = Calendar.current.startOfDay(for: .now)
            mode = .list
        }
        .simultaneousGesture(modeSwipeGesture)
    }

    private var modeSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                guard let direction = EdgeSwipe.horizontalDirection(value) else { return }
                let modes = TimelineMode.allCases
                guard let index = modes.firstIndex(of: mode) else { return }
                let offset = direction < 0 ? 1 : -1
                let destination = modes[(index + offset + modes.count) % modes.count]
                DispatchQueue.main.async { mode = destination }
            }
    }
}
