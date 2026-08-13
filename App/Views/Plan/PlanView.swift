import SwiftUI

private enum PlanMode {
    case overlay, todo

    var next: PlanMode { self == .overlay ? .todo : .overlay }
    var iconName: String { self == .overlay ? "checklist" : "rectangle.split.2x1" }
    var title: String { self == .overlay ? "计划与变化" : "一个个来" }
}

struct PlanView: View {
    let reselectSignal: Int
    let openOverlaySignal: Int
    let openTodoListSignal: Int
    let activationSignal: Int

    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: PlanMode = .overlay
    /// Set when a widget asked for the todo list, so `onAppear`'s reset to the
    /// overlay does not immediately undo it.
    @State private var pendingTodoListRequest = false

    init(reselectSignal: Int = 0, openOverlaySignal: Int = 0, openTodoListSignal: Int = 0, activationSignal: Int = 0) {
        self.reselectSignal = reselectSignal
        self.openOverlaySignal = openOverlaySignal
        self.openTodoListSignal = openTodoListSignal
        self.activationSignal = activationSignal
    }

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
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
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
        .onAppear {
            // A widget tap may have already chosen the todo list; don't stomp it.
            if pendingTodoListRequest {
                pendingTodoListRequest = false
                mode = .todo
            } else {
                mode = .overlay
            }
        }
        .onChange(of: reselectSignal) {
            mode = mode.next
        }
        .onChange(of: openOverlaySignal) {
            selectedDay = Calendar.current.startOfDay(for: .now)
            mode = .overlay
        }
        .onChange(of: openTodoListSignal) { _, signal in
            guard signal > 0 else { return }
            selectedDay = Calendar.current.startOfDay(for: .now)
            pendingTodoListRequest = true
            mode = .todo
        }
        .onChange(of: activationSignal) { _, signal in
            guard signal > 0 else { return }
            selectedDay = Calendar.current.startOfDay(for: .now)
            mode = .overlay
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    guard EdgeSwipe.horizontalDirection(value) != nil else { return }
                    let destination = mode.next
                    DispatchQueue.main.async { mode = destination }
                }
        )
    }
}
