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

enum LiveActivityRestartResult: Equatable {
    case restarted
    case noRunningTimer
    case disabledInApp
    case disabledBySystem
    case previousActivityStillEnding
    case failed(String)

    var message: String {
        switch self {
        case .restarted: return "实时活动已重新创建。"
        case .noRunningTimer: return "当前没有在计时，开始记录后实时活动会自动出现。"
        case .disabledInApp: return "TimeLog 的「实时活动（锁屏）」开关目前已关闭。"
        case .disabledBySystem: return "iOS 已禁止 TimeLog 的实时活动。请到「设置 > TimeLog > 实时活动」开启，并确认没有关闭系统的实时活动。"
        case .previousActivityStillEnding: return "旧实时活动仍在由系统结束；请等两秒后再点一次重启。"
        case .failed(let error): return "无法创建实时活动：\(error)"
        }
    }
}

enum WidgetRefresher {
    private static let logger = Logger(subsystem: "com.homarr.timelog", category: "LiveActivity")

    /// Keep the running timer eligible for the compact Dynamic Island slot.
    /// A zero relevance score is the ActivityKit default; iOS may keep that
    /// activity on the Lock Screen while declining to promote it into the
    /// System Aperture. TimeLog only owns one running activity, so it should
    /// always have the highest relevance while it is active.
    private static func liveContent(
        state: TimeLogActivityAttributes.ContentState
    ) -> ActivityContent<TimeLogActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: nil, relevanceScore: 1)
    }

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
            remainingEndTs: now.addingTimeInterval(remainingMs / 1000),
            entryID: entry.id
        )
        return hasActiveActivity ? .update(state) : .start(state)
    }

    @MainActor
    static func refreshAll(
        context: ModelContext,
        now: Date = .now,
        forceGoalReminders: Bool = false
    ) {
        Task(priority: .userInitiated) {
            // ActivityKit must run first. A LiveActivityIntent only gets a
            // short background execution window, while WidgetKit reloads can
            // be coalesced and should not delay creation of the activity.
            await updateActivity(context: context, now: now)
            await GoalReminderService.rescheduleIfAuthorized(
                in: context,
                now: now,
                force: forceGoalReminders
            )
            saveWidgetSnapshot(context: context, now: now)
            reloadWidgetTimelines()
        }
    }

    @MainActor
    static func refreshAllAwaitingActivityUpdate(
        context: ModelContext,
        now: Date = .now,
        forceGoalReminders: Bool = false
    ) async {
        await updateActivity(context: context, now: now)
        saveWidgetSnapshot(context: context, now: now)
        reloadWidgetTimelines()
        await GoalReminderService.rescheduleIfAuthorized(
            in: context,
            now: now,
            force: forceGoalReminders
        )
    }

    @MainActor
    static func refreshWidgetsOnly(context: ModelContext, now: Date = .now) {
        saveWidgetSnapshot(context: context, now: now)
        reloadWidgetTimelines()
    }

    /// Interactive widgets are not guaranteed to receive an automatic redraw
    /// after an App Intent on every iOS release. Explicitly refresh the todo
    /// surface as well as the two planning summaries that derive from it.
    static func reloadPlanningWidgetsAfterTodoIntent() {
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.todoWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.homeWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.lockScreenWidgetKind)
    }

    /// The home widget contains the "Plan & Changes" presentation. Reloading
    /// it creates a new large-widget timeline anchored to the current time,
    /// which also moves its red current-time ruler without waking unrelated
    /// widgets, the Live Activity, or calendar synchronization.
    static func reloadPlanAndChangesWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.homeWidgetKind)
    }

    /// Notes have their own large waterfall widget. Saving a note should not
    /// wait for its passive timeline, nor wake unrelated widgets or the Live
    /// Activity just to redraw a paragraph.
    static func reloadWaterfallWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.waterfallWidgetKind)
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
        // Reloading alone can leave the extension rendering the prior
        // app-group snapshot until its next database read. Publish the same
        // fresh anchor used by the Live Activity so widgets and the app change
        // together, including when a caller only used this convenience API.
        Task(priority: .userInitiated) {
            await updateActivity(context: context, now: .now)
            await GoalReminderService.rescheduleIfAuthorized(in: context)
            saveWidgetSnapshot(context: context, now: .now)
            reloadWidgetTimelines()
        }
    }

    /// Use after editing a goal or a medal: those edits must show up at once,
    /// independently of ordinary timer, memo, and widget updates.
    @MainActor
    static func saveAndSyncGoalWidgets(_ context: ModelContext) {
        try? context.save()
        AppGroup.markDataChanged()
        reloadGoalAndMedalWidgets()
        Task { @MainActor in
            await GoalReminderService.rescheduleIfAuthorized(in: context, force: true)
        }
    }

    /// Saves a recorded-time mutation and publishes it to every surface that
    /// derives totals from actual entries.  This must be used for direct entry
    /// edits too: asking WidgetKit to reload without bumping `dataRevision`
    /// lets the extension reuse its still-valid goal-history snapshot.
    @MainActor
    static func saveAndSyncActualTime(_ context: ModelContext, now: Date = .now) {
        try? context.save()
        AppGroup.markDataChanged()
        // Reminder scheduling is already throttled. Forcing it on every date
        // picker or drag update needlessly replaces notifications repeatedly.
        refreshAll(context: context, now: now)
        reloadGoalAndMedalWidgets()
    }

    /// Goal progress depends on completed actual time, unlike the operational
    /// widgets above. Rebuild its history only when a running time block has
    /// actually ended (or after an explicit goal/medal edit), rather than
    /// after every note save, todo tap, or widget-page change.
    static func reloadGoalAndMedalWidgets() {
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.goalWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.medalWidgetKind)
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
    // `Text(timerInterval:)` renders the elapsed time locally, so it does not
    // need a recurring ActivityKit update to keep counting. Reassert only
    // occasionally as a recovery measure; launch and foreground already
    // repair a missing activity immediately. Five-minute updates were doing
    // needless extension work throughout a long tracking session.
    static let keepAliveInterval: TimeInterval = 30 * 60

    /// Periodic re-assert of the Live Activity only.
    ///
    /// Deliberately does not reload widget timelines. Widgets refresh after a
    /// relevant edit or at the next day boundary; reloading them here would
    /// spawn a widget renderer process for no visible benefit. Returns
    /// immediately when there is nothing to keep alive.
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
    static func restartActivity(context: ModelContext, now: Date = .now) async -> LiveActivityRestartResult {
        guard LiveActivityPreferences.liveActivityEnabled() else {
            return .disabledInApp
        }
        guard let running = TrackingService.runningEntry(in: context), let category = running.category else {
            await endAllActivities()
            return .noRunningTimer
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return .disabledBySystem
        }

        await endAllActivities()
        // A just-ended activity is often still counted by ActivityKit for a
        // moment. Requesting its replacement during that window is commonly
        // rejected by the system, which made the manual recovery control look
        // like a no-op. Wait for removal when possible, with a bounded timeout
        // so a zombie activity cannot trap this button forever.
        for _ in 0..<24 {
            guard !Activity<TimeLogActivityAttributes>.activities.isEmpty else { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard Activity<TimeLogActivityAttributes>.activities.isEmpty else {
            logger.warning("Old Live Activity did not finish ending after six seconds")
            return .previousActivityStillEnding
        }

        let remaining = TrackingService.remainingMs(for: now, in: context, now: now)
        let state = TimeLogActivityAttributes.ContentState(
            categoryId: category.id,
            categoryName: category.name,
            categoryColorHex: category.colorHex,
            startTs: running.startTs,
            remainingMs: remaining,
            remainingEndTs: now.addingTimeInterval(remaining / 1000),
            entryID: running.id
        )
        // The Live Activity view reads its category buttons from the shared
        // snapshot. Publish it before requesting the presentation so the first
        // render is complete rather than briefly empty.
        saveWidgetSnapshot(context: context, now: now)
        var lastError = "未知错误"
        for attempt in 0..<5 {
            do {
                let activity = try Activity.request(
                    attributes: TimeLogActivityAttributes(),
                    content: liveContent(state: state),
                    pushType: nil
                )
                // `Activity.request` returning does not guarantee that the
                // system presentation is active yet. Confirm the exact new ID
                // is observable and active before telling Settings it worked.
                var becameActive = false
                for _ in 0..<12 {
                    if activity.activityState == .active,
                       Activity<TimeLogActivityAttributes>.activities.contains(where: { $0.id == activity.id }) {
                        becameActive = true
                        break
                    }
                    try? await Task.sleep(for: .milliseconds(250))
                }
                if becameActive {
                    // A first explicit update also wakes a presentation that
                    // was requested while Shortcuts/app processes were handing
                    // execution back to the system.
                    await activity.update(liveContent(state: state))
                    logger.info("Restarted and verified Live Activity on attempt \(attempt + 1): \(activity.id)")
                    reloadWidgetTimelines()
                    return .restarted
                }
                lastError = "系统创建了活动，但没有进入 active 状态"
                await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
            } catch {
                lastError = error.localizedDescription
                logger.warning("Live Activity restart attempt \(attempt + 1) failed: \(lastError)")
                if attempt < 4 {
                    // The first retry is quick; later retries give iOS time to
                    // clear its activity budget after the old item disappears.
                    let delay = min(2_000, 400 * (1 << attempt))
                    try? await Task.sleep(for: .milliseconds(delay))
                }
            }
        }
        logger.error("Failed to restart Live Activity: \(lastError)")
        return .failed(lastError)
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

        // Prefer the activity that already matches the running category when
        // an older build left duplicates. Otherwise keep the first active one.
        // Most importantly, a category change is normal content evolution and
        // must update this same activity — widget/background processes are
        // allowed to update an activity but may not be allowed to create one.
        let existingActivity = allActivities.first(where: {
            $0.activityState == .active
                && $0.content.state.categoryId == running?.category?.id
        }) ?? allActivities.first(where: { $0.activityState == .active })
            ?? allActivities.first

        // 1. Clean up duplicate activities (should only ever be one), while
        // preserving the primary item chosen above.
        if allActivities.count > 1 {
            logger.warning("Found \(allActivities.count) Live Activities, removing duplicates")
            for activity in allActivities where activity.id != existingActivity?.id {
                let finalState = activity.content.state
                await activity.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
            }
        }

        // 2. A category mismatch is expected after tapping an app/widget
        // category button. Keep the activity identity and update its state.
        // Ending it here previously made every background widget interaction
        // fail with "Target is not foreground" when it tried to recreate it.
        if let existing = existingActivity,
           let runningEntry = running,
           let category = runningEntry.category,
           existing.content.state.categoryId != category.id {
            logger.info("Live Activity category changed; updating existing activity \(existing.id)")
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
            let content = liveContent(state: state)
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
            let content = liveContent(state: state)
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
