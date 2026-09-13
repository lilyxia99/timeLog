import SwiftUI
import SwiftData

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
    let isActive: Bool

    @Environment(\.modelContext) private var context

    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)
    @State private var mode: PlanMode = .overlay
    /// Set when a widget asked for the todo list, so `onAppear`'s reset to the
    /// overlay does not immediately undo it.
    @State private var pendingTodoListRequest = false
    @State private var isRefreshingSubscriptions = false

    init(
        reselectSignal: Int = 0,
        openOverlaySignal: Int = 0,
        openTodoListSignal: Int = 0,
        activationSignal: Int = 0,
        isActive: Bool = true
    ) {
        self.reselectSignal = reselectSignal
        self.openOverlaySignal = openOverlaySignal
        self.openTodoListSignal = openTodoListSignal
        self.activationSignal = activationSignal
        self.isActive = isActive
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WeekStripView(selectedDay: $selectedDay)
                    .padding(.horizontal)

                switch mode {
                case .overlay:
                    PlanOverlayView(day: selectedDay, isActive: isActive)
                case .todo:
                    PlanTodoListView(day: selectedDay)
                }
            }
            .navigationTitle(mode.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 8) {
                        Button("今天") { selectedDay = Calendar.current.startOfDay(for: .now) }
                        DatePicker("选择日期", selection: $selectedDay, displayedComponents: .date)
                            .labelsHidden()
                            .datePickerStyle(.compact)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 14) {
                        if mode == .overlay {
                            Button(action: refreshSubscribedCalendars) {
                                Image(systemName: "arrow.clockwise")
                                    .rotationEffect(.degrees(isRefreshingSubscriptions ? 360 : 0))
                                    .animation(isRefreshingSubscriptions ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: isRefreshingSubscriptions)
                            }
                            .disabled(isRefreshingSubscriptions)
                            .accessibilityLabel("刷新所有订阅日历")
                        }
                        Button {
                            mode = mode.next
                        } label: {
                            Image(systemName: mode.iconName)
                        }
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

    private func refreshSubscribedCalendars() {
        guard !isRefreshingSubscriptions else { return }
        isRefreshingSubscriptions = true
        Task { @MainActor in
            await CalendarSubscriptionService.syncAll(in: context)
            await DeviceCalendarService.syncAll(in: context)
            WidgetRefresher.refreshAll(context: context)
            isRefreshingSubscriptions = false
        }
    }
}
