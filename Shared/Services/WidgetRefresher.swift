import SwiftData
import WidgetKit
import ActivityKit
import Foundation

enum ActivityAction: Equatable {
    case start(TimeLogActivityAttributes.ContentState)
    case update(TimeLogActivityAttributes.ContentState)
    case end
    case none
}

enum WidgetRefresher {
    static func decideActivityAction(
        runningEntry: TimeEntry?,
        hasActiveActivity: Bool,
        remainingMs: Double,
        now: Date = .now
    ) -> ActivityAction {
        guard let entry = runningEntry, let category = entry.category else {
            return hasActiveActivity ? .end : .none
        }
        let state = TimeLogActivityAttributes.ContentState(
            categoryId: category.id,
            categoryName: category.name,
            categoryColorHex: category.colorHex,
            startTs: entry.startTs,
            remainingMs: remainingMs
        )
        return hasActiveActivity ? .update(state) : .start(state)
    }

    @MainActor
    static func refreshAll(context: ModelContext, now: Date = .now) {
        WidgetCenter.shared.reloadAllTimelines()

        let running = TrackingService.runningEntry(in: context)
        let remaining = TrackingService.remainingMs(for: now, in: context, now: now)
        let existingActivity = Activity<TimeLogActivityAttributes>.activities.first
        let action = decideActivityAction(
            runningEntry: running,
            hasActiveActivity: existingActivity != nil,
            remainingMs: remaining,
            now: now
        )

        switch action {
        case .none:
            break
        case .start(let state):
            let content = ActivityContent(state: state, staleDate: nil)
            _ = try? Activity.request(
                attributes: TimeLogActivityAttributes(),
                content: content
            )
        case .update(let state):
            let content = ActivityContent(state: state, staleDate: nil)
            Task { await existingActivity?.update(content) }
        case .end:
            let finalState = existingActivity?.content.state
            Task {
                if let finalState {
                    await existingActivity?.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
                } else {
                    await existingActivity?.end(dismissalPolicy: .immediate)
                }
            }
        }
    }
}
