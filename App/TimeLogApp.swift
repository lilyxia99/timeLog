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
                    if UserDefaults.standard.bool(forKey: DailySummaryPreferences.remindersEnabledKey) {
                        await SummaryReminderService.rescheduleIfAuthorized()
                    }
                    await PlanReminderService.rescheduleIfAuthorized(in: context)
                    await AutomaticBackupService.backupIfNeeded(in: context)
                    scheduleAutomaticBackupRefresh()
                    // Subscribed calendars are read-only mirrors; pulling them
                    // on launch keeps them current without any user action.
                    await CalendarSubscriptionService.syncAll(in: context)
                    await DeviceCalendarService.syncAll(in: context)
                    scheduleNotionRefresh()
                }
                .task {
                    // Re-assert the Live Activity on a slow loop. iOS ends
                    // activities on its own after several hours and can drop
                    // one entirely when the app is terminated, which is how a
                    // running timer ended up with no lock screen presence at
                    // all. Re-asserting recreates it instead of waiting for the
                    // next data change.
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(WidgetRefresher.keepAliveInterval))
                        guard !Task.isCancelled else { break }
                        let context = ModelContext(container)
                        await WidgetRefresher.keepActivityAlive(context: context)
                    }
                }
                .onChange(of: scenePhase) { _, newPhase in
                    if newPhase == .active || newPhase == .background {
                        if newPhase == .active {
                            let latestRevision = AppGroup.dataRevision
                            if latestRevision != sharedDataRevision {
                                sharedDataRevision = latestRevision
                                // SwiftData does not merge writes made by the
                                // Widget process into an already-open context.
                                retainedPreviousContainer = container
                                container = ModelContainerFactory.makeShared(migratingLegacyAppStore: true)
                            }
                        }
                        Task { @MainActor in
                            let context = ModelContext(container)
                            await WidgetRefresher.refreshAllAwaitingActivityUpdate(context: context)
                            await AutomaticBackupService.backupIfNeeded(in: context)
                            await PlanReminderService.rescheduleIfAuthorized(in: context)
                            scheduleAutomaticBackupRefresh()
                            scheduleNotionRefresh()
                        }
                    }
                }
        }
        .backgroundTask(.appRefresh(Self.automaticBackupTaskIdentifier)) {
            Task { @MainActor in
                let context = ModelContext(container)
                await AutomaticBackupService.backupIfNeeded(in: context)
                scheduleAutomaticBackupRefresh()
            }
        }
        .backgroundTask(.appRefresh(Self.notionRefreshTaskIdentifier)) {
            Task { @MainActor in
                let context = ModelContext(container)
                await CalendarSubscriptionService.syncAll(in: context)
                scheduleNotionRefresh()
            }
        }
    }

    private func scheduleAutomaticBackupRefresh() {
        guard AutomaticBackupService.hasEnabledConfiguration else { return }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.automaticBackupTaskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: Self.automaticBackupTaskIdentifier)
        request.earliestBeginDate = Date().addingTimeInterval(AutomaticBackupSchedule.successInterval)
        // submitTaskRequest(_:completionHandler:) is 27.0-only; submit(_:) is
        // the back-deployable equivalent.
        if #available(iOS 27.0, *) {
            BGTaskScheduler.shared.submitTaskRequest(request) { error in
                if let error {
                    print("Automatic backup schedule failed: \(error.localizedDescription)")
                }
            }
        } else {
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                print("Automatic backup schedule failed: \(error.localizedDescription)")
            }
        }
    }

    /// iOS chooses the exact execution time, but this requests a recurring
    /// refresh at least every four hours and is re-submitted after each launch
    /// or refresh. Manual refresh remains available in Settings.
    private func scheduleNotionRefresh() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.notionRefreshTaskIdentifier)
        let request = BGAppRefreshTaskRequest(identifier: Self.notionRefreshTaskIdentifier)
        request.earliestBeginDate = Date().addingTimeInterval(4 * 60 * 60)
        if #available(iOS 27.0, *) {
            BGTaskScheduler.shared.submitTaskRequest(request) { error in
                if let error { print("Notion refresh schedule failed: \(error.localizedDescription)") }
            }
        } else {
            do {
                try BGTaskScheduler.shared.submit(request)
            } catch {
                print("Notion refresh schedule failed: \(error.localizedDescription)")
            }
        }
    }
}
