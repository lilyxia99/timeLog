import ActivityKit
import WidgetKit
import SwiftUI

struct TimeLogLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TimeLogActivityAttributes.self) { context in
            LiveActivityLockScreenView(state: context.state)
        } dynamicIsland: { context in
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Circle().fill(Color(hex: context.state.categoryColorHex)).frame(width: 10, height: 10)
                        Text(context.state.categoryName)
                            .font(.headline)
                            .lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 8) {
                        LiveStopButton(state: context.state)
                        Text(timerInterval: context.state.startTs...Date.distantFuture, countsDown: false)
                            .monospacedDigit()
                            .lineLimit(1)
                        // The bottom grid is categories only, so the note
                        // affordance lives up here too.
                        Link(destination: NoteShortcut.url()) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .accessibilityLabel("记备注")
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveActivityExpandedBottomView(state: context.state)
                }
            } compactLeading: {
                HStack(spacing: 3) {
                    Circle()
                        .fill(Color(hex: context.state.categoryColorHex))
                        .frame(width: 7, height: 7)
                    Text(context.state.categoryName)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.62)
                        .allowsTightening(true)
                        .frame(width: 39, alignment: .leading)
                        .contentTransition(.identity)
                }
                .frame(width: 50, alignment: .leading)
                .clipped()
                // Category changes initiated by App Intents otherwise use
                // ActivityKit's cross-fade/move transition. Mid-transition the
                // new label can be offset to the right and clipped by the
                // compact island's hard boundary.
                .transaction { transaction in transaction.animation = nil }
            } compactTrailing: {
                Text(timerInterval: context.state.startTs...Date.distantFuture, countsDown: false)
                    .font(.caption2)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .frame(width: 42, alignment: .trailing)
                    .contentTransition(.identity)
                    .transaction { transaction in transaction.animation = nil }
            } minimal: {
                Circle().fill(Color(hex: context.state.categoryColorHex))
            }
        }
    }

}

private struct LiveStopButton: View {
    let state: TimeLogActivityAttributes.ContentState

    var body: some View {
        if let id = state.entryID {
            Button(intent: StopDisplayedTimerIntent(entryID: id)) {
                Image(systemName: "stop.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.red)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止计时")
        }
    }
}

struct LiveActivityLockScreenView: View {
    let state: TimeLogActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: state.categoryColorHex)).frame(width: 10, height: 10)
                Text(state.categoryName).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                Text(timerInterval: state.startTs...Date.distantFuture, countsDown: false)
                    .monospacedDigit()
                    .lineLimit(1)
                LiveStopButton(state: state)
                Link(destination: NoteShortcut.url()) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13, weight: .semibold))
                }
                .accessibilityLabel("记备注")
            }
            HStack(spacing: 4) {
                Text("今剩")
                Text(timerInterval: .now...(state.remainingEndTs ?? Date.now.addingTimeInterval(state.remainingMs / 1000)), countsDown: true)
                    .monospacedDigit()
            }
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
        let all = WidgetSnapshotStore.load()?.categories ?? []
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        // Same category selection as the lock screen widget (follow-home or
        // custom), so the lock screen notification stays consistent with it.
        return WidgetStylePreferences.lockScreenIDs(allCategoryIDs: all.map(\.id))
            .compactMap { byID[$0] }
            .map { ($0.id, $0.name, $0.colorHex) }
    }

    var body: some View {
        // Show the same twelve selected categories as the Lock Screen widget.
        // The Live Activity has more vertical space, so it uses three rows of
        // four instead of making labels unnecessarily narrow.
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
            ForEach(categories, id: \.id) { category in
                Button(intent: startIntent(for: category)) {
                    Text(category.name)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .background(category.id == state.categoryId ? Color(hex: category.colorHex) : Color(hex: category.colorHex).opacity(0.5))
                        .foregroundStyle(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .strokeBorder(.white, lineWidth: category.id == state.categoryId ? 2 : 0)
                        )
                }
                .buttonStyle(.plain)
            }
            // Stop and 备注 deliberately do not live in this grid: it is for
            // switching category only, so every cell means the same thing.
            // 备注 sits in the header instead.
        }
    }

    private func startIntent(for category: (id: UUID, name: String, colorHex: String)) -> StartCategoryIntent {
        var intent = StartCategoryIntent()
        intent.category = CategoryEntity(id: category.id, name: category.name, colorHex: category.colorHex)
        return intent
    }
}
