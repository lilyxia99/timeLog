import SwiftData
import WidgetKit
import ActivityKit
import Foundation
import os

enum ActivityAction: Equatable {
    case start(TimeLogActivityAttributes.ContentState)
    case update(TimeLogActivityAttributes.ContentState)
    case end
    case none
}

enum WidgetRefresher {
    private static let logger = Logger(subsystem: "com.homarr.timelog", category: "LiveActivity")

    static func optimisticStartSnapshot(
        previous: WidgetSnapshot?,
        category: WidgetCategorySnapshot,
        startTs: Date
    ) -> WidgetSnapshot {
        var categories = previous?.categories ?? []
        if let index = categories.firstIndex(where: { $0.id == category.id }) {
            categories[index] = category
        } else {
            categories.append(category)
        }
        return WidgetSnapshot(
            categories: categories,
            runningCategoryID: category.id,
            runningCategoryName: category.name,
            runningCategoryColorHex: category.colorHex,
            runningStartTs: startTs,
            savedAt: startTs,
            isOptimistic: true
        )
    }

    static func optimisticStopSnapshot(previous: WidgetSnapshot?, now: Date) -> WidgetSnapshot? {
        guard let previous else { return nil }
        return WidgetSnapshot(
            categories: previous.categories,
            runningCategoryID: nil,
            runningCategoryName: nil,
            runningCategoryColorHex: nil,
            runningStartTs: nil,
            savedAt: now,
            isOptimistic: true
        )
    }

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
            remainingMs: remainingMs,
            remainingEndTs: now.addingTimeInterval(remainingMs / 1000)
        )
        return hasActiveActivity ? .update(state) : .start(state)
    }

    @MainActor
    static func refreshAll(context: ModelContext, now: Date = .now) {
        Task(priority: .userInitiated) {
            // ActivityKit must run first. A LiveActivityIntent only gets a
            // short background execution window, while WidgetKit reloads can
            // be coalesced and should not delay creation of the activity.
            await updateActivity(context: context, now: now)
            saveWidgetSnapshot(context: context, now: now)
            reloadWidgetTimelines()
        }
    }

    @MainActor
    static func refreshAllAwaitingActivityUpdate(context: ModelContext, now: Date = .now) async {
        await updateActivity(context: context, now: now)
        saveWidgetSnapshot(context: context, now: now)
        reloadWidgetTimelines()
    }

    @MainActor
    static func refreshWidgetsOnly(context: ModelContext, now: Date = .now) {
        saveWidgetSnapshot(context: context, now: now)
        reloadWidgetTimelines()
    }

    @MainActor
    static func publishOptimisticStart(
        categoryID: UUID,
        categoryName: String,
        categoryColorHex: String,
        startTs: Date
    ) {
        let category = WidgetCategorySnapshot(
            id: categoryID,
            name: categoryName,
            colorHex: categoryColorHex
        )
        let snapshot = optimisticStartSnapshot(
            previous: WidgetSnapshotStore.load(),
            category: category,
            startTs: startTs
        )
        WidgetSnapshotStore.save(snapshot)
        reloadWidgetTimelines()
    }

    @MainActor
    static func publishOptimisticStop(now: Date = .now) {
        guard let snapshot = optimisticStopSnapshot(
            previous: WidgetSnapshotStore.load(),
            now: now
        ) else { return }
        WidgetSnapshotStore.save(snapshot)
        reloadWidgetTimelines()
    }

    static func makeWidgetSnapshot(context: ModelContext, now: Date = .now) -> WidgetSnapshot {
        let descriptor = FetchDescriptor<Category>(sortBy: [SortDescriptor<Category>(\.sortOrder)])
        let categories = (try? context.fetch(descriptor)) ?? []
        let running = TrackingService.runningEntry(in: context)
        return WidgetSnapshot(
            categories: categories.map {
                WidgetCategorySnapshot(id: $0.id, name: $0.name, colorHex: $0.colorHex)
            },
            runningCategoryID: running?.category?.id,
            runningCategoryName: running?.category?.name,
            runningCategoryColorHex: running?.category?.colorHex,
            runningStartTs: running?.startTs,
            savedAt: now
        )
    }

    private static func saveWidgetSnapshot(context: ModelContext, now: Date) {
        WidgetSnapshotStore.save(makeWidgetSnapshot(context: context, now: now))
    }

    /// Saves and pushes the change out to every widget.
    ///
    /// Todo edits used to only `context.save()`, so a newly added todo sat
    /// invisible in the widget until its next scheduled refresh (up to 15
    /// minutes). Every mutation the widgets can display should go through here.
    @MainActor
    static func saveAndSyncWidgets(_ context: ModelContext) {
        try? context.save()
        AppGroup.markDataChanged()
        reloadWidgetTimelines()
    }

    static func reloadWidgetTimelines() {
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.homeWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.lockScreenWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.waterfallWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.todoWidgetKind)
    }

    /// Checks Live Activity authorization status and logs guidance.
    /// The system handles the permission prompt automatically based on
    /// NSSupportsLiveActivities in Info.plist — no explicit request needed
    /// on iOS 17+. This function is compiled into both the app and widget
    /// extension targets, so it must not call app-only APIs.
    @MainActor
    static func ensureLiveActivityAuthorization() async {
        let info = ActivityAuthorizationInfo()
        if info.areActivitiesEnabled {
            logger.info("Live Activities are enabled")
        } else {
            logger.warning("Live Activities are NOT enabled. Enable in Settings > TimeLog > Live Activities")
        }
    }

    /// How often a foregrounded app re-asserts the Live Activity. iOS ends
    /// activities on its own after several hours and can drop one when the app
    /// is terminated; re-asserting recreates it rather than waiting for the
    /// next data change.
    static let keepAliveInterval: TimeInterval = 300

    /// Periodic re-assert of the Live Activity only.
    ///
    /// Deliberately does not reload widget timelines: the widget provider
    /// already returns a `.after(+1 minute)` policy, so WidgetKit refreshes on
    /// its own. Reloading them here would spawn a widget renderer process every
    /// interval for no benefit — and widget reloads are a budgeted resource on
    /// real devices. Returns immediately when there is nothing to keep alive.
    @MainActor
    static func keepActivityAlive(context: ModelContext, now: Date = .now) async {
        let hasActivity = !Activity<TimeLogActivityAttributes>.activities.isEmpty
        let isTracking = TrackingService.runningEntry(in: context) != nil
        guard hasActivity || isTracking else { return }
        await updateActivity(context: context, now: now)
    }

    /// Tears down any existing activity and starts a fresh one for the running
    /// timer. Backs the manual "重启实时活动" control, which is the user's
    /// escape hatch when the system has left a zombie or missing activity.
    @MainActor
    static func restartActivity(context: ModelContext, now: Date = .now) async {
        await endAllActivities()
        await updateActivity(context: context, now: now)
    }

    /// Ends all active Live Activities for this app. Used for cleanup.
    @MainActor
    static func endAllActivities() async {
        for activity in Activity<TimeLogActivityAttributes>.activities {
            let finalState = activity.content.state
            await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
            logger.info("Ended activity for cleanup: \(activity.id)")
        }
    }

    @MainActor
    static func updateActivity(context: ModelContext, now: Date) async {
        let allActivities = Activity<TimeLogActivityAttributes>.activities

        // Respect the user's Live Activity switch. When disabled, tear down
        // any lingering system activity and bail out before starting a new one.
        guard LiveActivityPreferences.liveActivityEnabled() else {
            for activity in allActivities {
                let finalState = activity.content.state
                await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
                logger.info("Ended activity (Live Activity disabled): \(activity.id)")
            }
            return
        }

        let running = TrackingService.runningEntry(in: context)
        let remaining = TrackingService.remainingMs(for: now, in: context, now: now)

        // 1. Clean up duplicate activities (should only ever be one)
        if allActivities.count > 1 {
            logger.warning("Found \(allActivities.count) Live Activities, removing duplicates")
            for activity in allActivities.dropFirst() {
                let finalState = activity.content.state
                await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
            }
        }

        var existingActivity = allActivities.first

        // 2. Detect stale activity: the running entry's category doesn't match
        //    the activity's stored category. This happens after a crash, force
        //    quit, or app update left a zombie activity in the system.
        if let existing = existingActivity,
           let runningEntry = running,
           let category = runningEntry.category,
           existing.content.state.categoryId != category.id {
            logger.info("Stale activity detected (category mismatch), ending and restarting")
            let finalState = existing.content.state
            await existing.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
            existingActivity = nil
        }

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
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                logger.warning("Live Activities are NOT enabled in system settings")
                return
            }
            // No stale date: every time-dependent value on screen is a
            // self-updating `Text(timerInterval:)`, so the content is never
            // actually out of date. A stale date made the system dim and
            // eventually evict a perfectly good activity after an hour.
            let content = ActivityContent(state: state, staleDate: nil)
            do {
                let activity = try Activity.request(
                    attributes: TimeLogActivityAttributes(),
                    content: content,
                    pushType: nil
                )
                logger.info("Started activity: \(activity.id)")
            } catch {
                logger.error("Failed to start Live Activity: \(error.localizedDescription)")
            }
        case .update(let state):
            let content = ActivityContent(state: state, staleDate: nil)
            await existingActivity?.update(content)
            logger.info("Updated activity: \(existingActivity?.id ?? "")")
        case .end:
            for activity in allActivities {
                let finalState = activity.content.state
                await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
                logger.info("Ended activity: \(activity.id)")
            }
        }
    }
}
