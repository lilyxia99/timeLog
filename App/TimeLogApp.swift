import SwiftUI
import SwiftData
import ActivityKit
import BackgroundTasks

@main
struct TimeLogApp: App {
    private static let automaticBackupTaskIdentifier = "com.homarr.timelog.automatic-backup"
    private static let notionRefreshTaskIdentifier = "com.homarr.timelog.notion-calendar-refresh"
    @State private var container = ModelContainerFactory.makeShared(migratingLegacyAppStore: true)
    // Keep the immediately previous container alive while SwiftUI removes
    // views backed by its query results. Releasing it in the same transaction
    // can invalidate Category/TimeEntry instances during body evaluation when
    // the widget has changed the shared store in the background.
    @State private var retainedPreviousContainer: ModelContainer?
    @AppStorage("appAppearance", store: UserDefaults(suiteName: AppGroup.id)) private var appearanceRaw = AppAppearance.system.rawValue
    @Environment(\.scenePhase) private var scenePhase
    @State private var sharedDataRevision = AppGroup.dataRevision
    @State private var isInitialDataRefreshing = false

    private var appearance: AppAppearance {
        AppAppearance(rawValue: appearanceRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .id(sharedDataRevision)
                .modelContainer(container)
                .preferredColorScheme(appearance.colorScheme)
                .task {
                    let context = ModelContext(container)
                    // Calendar mirrors refresh while the app is open. Cancel
                    // any legacy calendar job, while leaving the intentionally
                    // once-daily WebDAV backup available.
                    cancelCalendarBackgroundRefresh()
                    // Runs before anything reads plans: clears records left
                    // pointing at deleted plans, which otherwise make SwiftData
                    // abort with "backing data could no longer be found" every
                    // single time the todo list is opened.
                    PlanDeletion.pruneOrphans(in: context)
                    PlanCompletionService.migrateLegacyRecurringDone(in: context)
                    // Request Live Activity authorization if the user hasn't
                    // been prompted yet. Safe to call every launch.
                    await WidgetRefresher.ensureLiveActivityAuthorization()
                    // Reconcile a missing Live Activity whenever the app is
                    // launched. This also repairs a running timer whose system
                    // activity was dismissed or lost while the app was away.
                    await WidgetRefresher.refreshAllAwaitingActivityUpdate(context: context)
                    // Let the cached timeline render before doing optional
                    // maintenance and network reconciliation. The app already
                    // has persisted subscription rows, so waiting here never
                    // needs to hold the first screen hostage.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        isInitialDataRefreshing = true
                        defer { isInitialDataRefreshing = false }
                        if UserDefaults.standard.bool(forKey: DailySummaryPreferences.remindersEnabledKey) {
                            await SummaryReminderService.rescheduleIfAuthorized()
                        }
                        await PlanReminderService.rescheduleIfAuthorized(in: context)
                        await syncCalendarsAndBackupIfNeeded(in: context)
                        scheduleAutomaticBackupRefresh()
                        // Subscribed calendars are read-only mirrors. The
                        // local rows are ready immediately; only refresh a
                        // stale mirror so reopening the app does not repeat a
                        // costly 240-day calendar expansion.
                        await CalendarSubscriptionService.syncStaleSubscriptions(
                            in: context,
                            minimumRefreshInterval: 15 * 60
                        )
                        await DeviceCalendarService.syncStaleSubscriptions(
                            in: context,
                            minimumRefreshInterval: 15 * 60
                        )
                    }
                }
                .task(id: scenePhase) {
                    // The system renders the Live Activity's timer itself.
                    // Launch and foreground already repair a missing activity,
                    // so never wake the app in the background only to repeat a
                    // recovery check during a long-running block.
                    guard scenePhase == .active else { return }
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(WidgetRefresher.keepAliveInterval))
                        guard !Task.isCancelled, scenePhase == .active else { break }
                        let context = ModelContext(container)
                        await WidgetRefresher.keepActivityAlive(context: context)
                    }
                }
                .overlay(alignment: .top) {
                    if isInitialDataRefreshing {
                        Label("加载中…", systemImage: "arrow.triangle.2.circlepath")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(.regularMaterial, in: Capsule())
                            .padding(.top, 8)
                            .transition(.opacity)
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active {
                        let latestRevision = AppGroup.dataRevision
                        if latestRevision != sharedDataRevision {
                            sharedDataRevision = latestRevision
                            // SwiftData does not merge writes made by the
                            // Widget process into an already-open context.
                            retainedPreviousContainer = container
                            container = ModelContainerFactory.makeShared(migratingLegacyAppStore: true)
                        }
                        Task { @MainActor in
                            let context = ModelContext(container)
                            // Foregrounding only needs to repair/reassert the
                            // Live Activity. WidgetKit already owns its refresh
                            // schedule, so avoid rebuilding every widget each
                            // time the user briefly leaves and returns.
                            await WidgetRefresher.keepActivityAlive(context: context)
                            await syncCalendarsAndBackupIfNeeded(in: context)
                            await PlanReminderService.rescheduleIfAuthorized(in: context)
                            scheduleAutomaticBackupRefresh()
                        }
                    } else if newPhase == .background {
                        // Calendar mirrors never wake the app. WebDAV backup
                        // is the sole scheduled background task and is limited
                        // by its existing once-daily due check.
                        cancelCalendarBackgroundRefresh()
                        scheduleAutomaticBackupRefresh()
                    }
                }
        }
        .backgroundTask(.appRefresh(Self.automaticBackupTaskIdentifier)) {
            Task { @MainActor in
                let context = ModelContext(container)
                await syncCalendarsAndBackupIfNeeded(in: context)
                scheduleAutomaticBackupRefresh()
            }
        }
    }

    /// Keeps the old network-calendar refresh job from running after the app
    /// leaves the screen. Calendar subscriptions catch up in the foreground.
    private func cancelCalendarBackgroundRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.notionRefreshTaskIdentifier)
    }

    private func scheduleAutomaticBackupRefresh() {
        guard AutomaticBackupService.hasEnabledConfiguration else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.automaticBackupTaskIdentifier)
            return
        }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.automaticBackupTaskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: Self.automaticBackupTaskIdentifier)
        request.earliestBeginDate = Date().addingTimeInterval(AutomaticBackupSchedule.successInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            print("Automatic backup schedule failed: \(error.localizedDescription)")
        }
    }

    /// The once-daily backup wake doubles as the one permitted background
    /// calendar refresh. Sync first so the backup and local calendar mirror
    /// represent the same point in time; ordinary calendar polling remains
    /// disabled while the app is closed.
    @MainActor
    private func syncCalendarsAndBackupIfNeeded(in context: ModelContext, now: Date = .now) async {
        guard AutomaticBackupService.isBackupDue(now: now) else { return }
        await CalendarSubscriptionService.syncAll(in: context)
        await DeviceCalendarService.syncAll(in: context)
        await AutomaticBackupService.backupIfNeeded(in: context, now: now)
    }
}
