import SwiftUI

struct RootTabView: View {
    var body: some View {
        TabView {
            TimelineView()
                .tabItem { Label("时间线", systemImage: "clock") }
            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape") }
        }
    }
}
