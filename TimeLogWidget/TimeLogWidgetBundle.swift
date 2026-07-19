import WidgetKit
import SwiftUI

@main
struct TimeLogWidgetBundle: WidgetBundle {
    var body: some Widget {
        EmptyWidgetPlaceholder()
    }
}

struct EmptyWidgetPlaceholder: Widget {
    let kind = "EmptyWidgetPlaceholder"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: EmptyProvider()) { _ in
            Text("TimeLog")
        }
        .configurationDisplayName("TimeLog")
        .description("Placeholder — replaced in Task 14.")
    }
}

struct EmptyEntry: TimelineEntry { let date: Date }

struct EmptyProvider: TimelineProvider {
    func placeholder(in context: Context) -> EmptyEntry { EmptyEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (EmptyEntry) -> Void) {
        completion(EmptyEntry(date: .now))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<EmptyEntry>) -> Void) {
        completion(Timeline(entries: [EmptyEntry(date: .now)], policy: .never))
    }
}
