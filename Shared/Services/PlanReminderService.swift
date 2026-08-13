import Foundation
import SwiftData
import UserNotifications

/// Schedules only the individual todos whose reminder toggle is enabled.
/// Calendar-style local notifications are materialized for the next few weeks
/// so all recurrence rules (including monthly ones) behave consistently.
enum PlanReminderService {
    private static let identifierPrefix = "com.homarr.timelog.plan-reminder."
    private static let scheduleDays = 45
    private static let requestLimit = 60 // iOS allows at most 64 pending requests.

    /// Everything one notification needs, as plain values.
    ///
    /// The models are read on the main actor and turned into these up front:
    /// scheduling awaits the notification centre repeatedly, and a `PlanEntry`
    /// held across those suspension points would be touched off the main actor
    /// — which is what made adding a reminder crash now and then.
    struct Reminder: Equatable {
        let identifier: String
        let body: String
        let fireDate: Date
    }

    @MainActor
    static func requestAuthorizationAndSchedule(in context: ModelContext) async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            guard granted else { return false }
            await schedule(in: context)
            return true
        } catch {
            return false
        }
    }

    @MainActor
    static func rescheduleIfAuthorized(in context: ModelContext) async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        await schedule(in: context)
    }

    @MainActor
    static func schedule(in context: ModelContext, now: Date = .now) async {
        let reminders = pendingReminders(in: context, now: now)
        await apply(reminders)
    }

    /// Reads the store and works out what should be scheduled. Main-actor and
    /// synchronous: no model outlives this call.
    @MainActor
    static func pendingReminders(
        in context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [Reminder] {
        let plans = ((try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []).filter(\.reminderEnabled)
        let completions = (try? context.fetch(FetchDescriptor<PlanCompletion>())) ?? []
        let skipped = (try? context.fetch(FetchDescriptor<PlanSkippedOccurrence>())) ?? []
        let dayStart = calendar.startOfDay(for: now)
        var candidates: [Reminder] = []

        for offset in 0...scheduleDays {
            guard let day = calendar.date(byAdding: .day, value: offset, to: dayStart) else { continue }
            for plan in plans where PlanOccurrenceService.occurs(plan, on: day, skipped: skipped, calendar: calendar) {
                guard !PlanCompletionService.isDone(plan, on: day, completions: completions) else { continue }
                guard let start = calendar.date(byAdding: .minute, value: plan.startMin, to: day) else { continue }
                let fireDate = start.addingTimeInterval(-Double(max(0, plan.reminderMinutesBefore)) * 60)
                guard fireDate > now else { continue }
                let dayKey = PlanCompletion.dayKey(for: day, calendar: calendar)
                candidates.append(
                    Reminder(
                        identifier: "\(identifierPrefix)\(plan.id.uuidString).\(dayKey)",
                        body: plan.todo.isEmpty ? (plan.category?.name ?? "计划待办") : plan.todo,
                        fireDate: fireDate
                    )
                )
            }
        }

        return Array(candidates.sorted { $0.fireDate < $1.fireDate }.prefix(requestLimit))
    }

    /// Replaces this app's pending reminders with `reminders`. Touches only
    /// value types, so it is safe anywhere.
    static func apply(_ reminders: [Reminder], calendar: Calendar = .current) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
        )

        for reminder in reminders {
            let content = UNMutableNotificationContent()
            content.title = "待办提醒"
            content.body = reminder.body
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute], from: reminder.fireDate
                ),
                repeats: false
            )
            try? await center.add(
                UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger)
            )
        }
    }
}
