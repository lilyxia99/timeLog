import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            TimelineView()
                .tabItem { Label("时间线", systemImage: "clock") }
            PlanView()
                .tabItem { Label("计划", systemImage: "calendar") }
            StatsView()
                .tabItem { Label("统计", systemImage: "chart.pie") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}
