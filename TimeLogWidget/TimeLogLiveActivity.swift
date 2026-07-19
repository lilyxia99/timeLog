import ActivityKit
import WidgetKit
import SwiftUI
import SwiftData

struct TimeLogLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimeLogActivityAttributes.self) { context in
            LiveActivityLockScreenView(state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Circle().fill(Color(hex: context.state.categoryColorHex)).frame(width: 10, height: 10)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(elapsedText(from: context.state.startTs))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveActivityExpandedBottomView(state: context.state)
                }
            } compactLeading: {
                Circle().fill(Color(hex: context.state.categoryColorHex)).frame(width: 10, height: 10)
            } compactTrailing: {
                Text(context.state.categoryName)
                    .font(.caption2)
                    .lineLimit(1)
            } minimal: {
                Circle().fill(Color(hex: context.state.categoryColorHex))
            }
        }
    }

    private func elapsedText(from start: Date) -> String {
        TimeFormatting.fmtClock(Date.now.timeIntervalSince(start) * 1000)
    }
}

struct LiveActivityLockScreenView: View {
    let state: TimeLogActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(Color(hex: state.categoryColorHex)).frame(width: 10, height: 10)
                Text(state.categoryName).font(.headline)
                Spacer()
                Text(TimeFormatting.fmtClock(Date.now.timeIntervalSince(state.startTs) * 1000))
                    .monospacedDigit()
            }
            Text("今剩 \(TimeFormatting.fmtDur(state.remainingMs))")
                .font(.caption)
                .foregroundStyle(.secondary)
            LiveActivityExpandedBottomView(state: state)
        }
        .padding()
        .activityBackgroundTint(.black)
    }
}

struct LiveActivityExpandedBottomView: View {
    let state: TimeLogActivityAttributes.ContentState

    private var categories: [(id: UUID, name: String, colorHex: String)] {
        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let fetched = (try? context.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        return fetched.map { ($0.id, $0.name, $0.colorHex) }
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
            ForEach(categories, id: \.id) { category in
                Button(intent: startIntent(for: category.id)) {
                    Text(category.name)
                        .font(.caption2)
                        .lineLimit(1)
                        .padding(4)
                        .frame(maxWidth: .infinity)
                        .background(category.id == state.categoryId ? Color(hex: category.colorHex) : Color(hex: category.colorHex).opacity(0.5))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(.white, lineWidth: category.id == state.categoryId ? 2 : 0)
                        )
                }
                .buttonStyle(.plain)
            }
            Button(intent: StopTrackingIntent()) {
                Text("■ 停止")
                    .font(.caption2)
                    .padding(4)
                    .frame(maxWidth: .infinity)
                    .background(Color.red)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
        }
    }

    private func startIntent(for categoryId: UUID) -> StartCategoryIntent {
        var intent = StartCategoryIntent()
        intent.categoryId = categoryId.uuidString
        return intent
    }
}
