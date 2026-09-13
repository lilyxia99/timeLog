import SwiftUI

private enum RootTab: Hashable, CaseIterable {
    case timeline, plan, stats, settings

    var title: String {
        switch self {
        case .timeline: return "时间线"
        case .plan: return "计划"
        case .stats: return "统计"
        case .settings: return "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .timeline: return "clock"
        case .plan: return "calendar"
        case .stats: return "chart.pie"
        case .settings: return "gearshape"
        }
    }
}

struct RootTabView: View {
    @State private var selectedTab: RootTab = .timeline
    @State private var timelineReselectSignal = 0
    @State private var planReselectSignal = 0
    @State private var planOverlayOpenSignal = 0
    @State private var statsReselectSignal = 0
    @State private var timelineNoteFocusSignal = 0
    @State private var statsWaterfallSignal = 0
    @State private var statsGoalsSignal = 0
    @State private var planTodoListSignal = 0
    @State private var planActivationSignal = 0
    /// Avoid constructing all four data-heavy tabs during launch. A tab stays
    /// alive after its first visit so its navigation state is still preserved
    /// when the user comes back.
    @State private var loadedTabs: Set<RootTab> = [.timeline]
    /// The app's one note editor — see `NoteEditCenter`.
    @State private var noteEditCenter = NoteEditCenter()

    var body: some View {
        NoteEditHost {
        VStack(spacing: 0) {
            ZStack {
                if loadedTabs.contains(.timeline) {
                    tabContent(.timeline) {
                        TimelineView(
                            reselectSignal: timelineReselectSignal,
                            noteFocusSignal: timelineNoteFocusSignal,
                            isActive: selectedTab == .timeline
                        )
                    }
                }
                if loadedTabs.contains(.plan) {
                    tabContent(.plan) {
                        PlanView(
                            reselectSignal: planReselectSignal,
                            openOverlaySignal: planOverlayOpenSignal,
                            openTodoListSignal: planTodoListSignal,
                            activationSignal: planActivationSignal,
                            isActive: selectedTab == .plan
                        )
                    }
                }
                if loadedTabs.contains(.stats) {
                    tabContent(.stats) {
                        StatsView(
                            reselectSignal: statsReselectSignal,
                            openWaterfallSignal: statsWaterfallSignal,
                            openGoalsSignal: statsGoalsSignal
                        )
                    }
                }
                if loadedTabs.contains(.settings) {
                    tabContent(.settings) { SettingsView() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Divider()
            fixedTabBar
        }
        // The tab bar belongs at the bottom of the screen at all times. Without
        // this the keyboard shrinks the safe area and lifts the whole stack,
        // leaving the four tabs floating on top of the keyboard.
        .ignoresSafeArea(.keyboard, edges: .bottom)

        .onOpenURL { url in
            guard url.scheme?.lowercased() == "timelog" else { return }
            switch url.host?.lowercased() {
            case "plan-and-actual":
                loadedTabs.insert(.plan)
                selectedTab = .plan
                planOverlayOpenSignal += 1
            case "note":
                // From the widget / Live Activity "记备注" button: jump to the
                // running entry's note. A widget has no keyboard, so the most
                // it can do is take you straight to the field.
                loadedTabs.insert(.timeline)
                selectedTab = .timeline
                timelineNoteFocusSignal += 1
            case "waterfall":
                // Tapping the notes-waterfall widget lands on the same view.
                loadedTabs.insert(.stats)
                selectedTab = .stats
                statsWaterfallSignal += 1
            case "goals":
                loadedTabs.insert(.stats)
                selectedTab = .stats
                statsGoalsSignal += 1
            case "todos":
                // Tapping the todo widget lands on the todo list, not the
                // plan/actual overlay.
                loadedTabs.insert(.plan)
                selectedTab = .plan
                planTodoListSignal += 1
            default:
                break
            }
        }
        }
        .environment(noteEditCenter)
    }

    @ViewBuilder
    private func tabContent<Content: View>(
        _ tab: RootTab,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .opacity(selectedTab == tab ? 1 : 0)
            .allowsHitTesting(selectedTab == tab)
            .accessibilityHidden(selectedTab != tab)
            .zIndex(selectedTab == tab ? 1 : 0)
    }

    private var fixedTabBar: some View {
        HStack(spacing: 6) {
            fixedTabButton(.timeline)
            fixedTabButton(.plan)
            fixedTabButton(.stats)
            fixedTabButton(.settings)
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .frame(height: 68)
        .background(Color(.systemBackground))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 18)
                .onEnded { value in
                    guard let direction = EdgeSwipe.horizontalDirection(value) else { return }
                    let tabs = RootTab.allCases
                    guard let index = tabs.firstIndex(of: selectedTab) else { return }
                    let offset = direction < 0 ? 1 : -1
                    let destination = tabs[(index + offset + tabs.count) % tabs.count]
                    DispatchQueue.main.async { select(destination) }
                }
        )
    }

    private func fixedTabButton(_ tab: RootTab) -> some View {
        Button {
            select(tab)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 22, weight: .semibold))
                Text(tab.title)
                    .font(.caption2)
                    .fontWeight(.semibold)
            }
            .foregroundStyle(selectedTab == tab ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(selectedTab == tab ? Color.accentColor.opacity(0.12) : Color(.secondarySystemBackground))
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
    }

    private func select(_ tab: RootTab) {
        loadedTabs.insert(tab)
        if selectedTab == tab {
            sendReselectSignal(for: tab)
        } else {
            selectedTab = tab
            if tab == .plan { planActivationSignal += 1 }
        }
    }

    private func sendReselectSignal(for tab: RootTab) {
        switch tab {
        case .timeline:
            timelineReselectSignal += 1
        case .plan:
            planReselectSignal += 1
        case .stats:
            statsReselectSignal += 1
        case .settings:
            break
        }
    }
}
