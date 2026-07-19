import SwiftUI

struct TimelineView: View {
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: .now)

    var body: some View {
        NavigationStack {
            TimelineListView(day: selectedDay)
                .navigationTitle("时间线")
        }
    }
}
