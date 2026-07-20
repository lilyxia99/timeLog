import SwiftUI

private enum PlanMode {
    case overlay, todo

    var next: PlanMode { self == .overlay ? .todo : .overlay }
    var iconName: String { self == .overlay ? "checklist" : "rectangle.split.2x1" }
}

struct PlanView: View {
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: PlanMode = .overlay

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStripView(selectedDay: $selectedDay)
                    .padding(.horizontal)

                switch mode {
                case .overlay:
                    PlanOverlayView(day: selectedDay)
                case .todo:
                    PlanTodoListView(day: selectedDay)
                }
            }
            .navigationTitle("计划")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("今天") { selectedDay = Calendar.current.startOfDay(for: .now) }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        mode = mode.next
                    } label: {
                        Image(systemName: mode.iconName)
                    }
                }
            }
        }
    }
}
