import Foundation
import SwiftData
import UserNotifications

/// Materialises goal warnings as local notifications. Minimum goals are
/// checked at their chosen deadline; daily maximum goals can also schedule a
/// warning against the currently running matching time block.
enum GoalReminderService {
    private static let identifierPrefix = "com.homarr.timelog.goal-warning."
    private static let requestLimit = 20
    private static let lastScheduleKey = "goalReminderLastScheduleTs"
    /// Editing a note or moving a block can call the general widget sync path
    /// several times in a few seconds. Replacing every pending notification on
    /// each of those saves is both unnecessary and expensive on a real phone.
    private static let minimumRescheduleInterval: TimeInterval = 60

    enum ReminderKind: String {
        case minimum
        case maximum
    }

    struct Reminder: Equatable {
        let identifier: String
        let kind: ReminderKind
        let title: String
        let body: String
        let fireDate: Date
    }

    @MainActor
    static func requestAuthorizationAndSchedule(in context: ModelContext) async -> Bool {
        guard canUseNotificationCenter else { return false }
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
            guard granted else { return false }
            await schedule(in: context)
            return true
        } catch {
            return false
        }
    }

    @MainActor
    static func rescheduleIfAuthorized(
        in context: ModelContext,
        now: Date = .now,
        force: Bool = false
    ) async {
        guard canUseNotificationCenter else { return }
        let defaults = UserDefaults(suiteName: AppGroup.id) ?? .standard
        let lastSchedule = Date(timeIntervalSince1970: defaults.double(forKey: lastScheduleKey))
        if !force,
           defaults.object(forKey: lastScheduleKey) != nil,
           now.timeIntervalSince(lastSchedule) >= 0,
           now.timeIntervalSince(lastSchedule) < minimumRescheduleInterval {
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
        else { return }
        defaults.set(now.timeIntervalSince1970, forKey: lastScheduleKey)
        await schedule(in: context, now: now)
    }

    @MainActor
    static func schedule(in context: ModelContext, now: Date = .now) async {
        await apply(pendingReminders(in: context, now: now))
    }

    @MainActor
    static func pendingReminders(
        in context: ModelContext,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [Reminder] {
        let goals = ((try? context.fetch(FetchDescriptor<HabitGoal>())) ?? [])
            .filter { $0.enabled && $0.warningEnabled }
        guard !goals.isEmpty else { return [] }
        // Warnings only compare the current day/week/month. Future periods
        // contain no entries yet, so loading years of history here only heats
        // the phone and delays every widget interaction that triggers a sync.
        let today = calendar.startOfDay(for: now)
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? today
        let monthStart = calendar.dateInterval(of: .month, for: now)?.start ?? today
        let periodStart = min(today, weekStart, monthStart)
        let fetchStart = calendar.date(byAdding: .day, value: -1, to: periodStart) ?? periodStart
        var entryDescriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.startTs >= fetchStart },
            sortBy: [SortDescriptor(\.startTs)]
        )
        entryDescriptor.fetchLimit = 5_000
        let entries = (try? context.fetch(entryDescriptor)) ?? []
        var reminders: [Reminder] = []

        for goal in goals {
            switch goal.kind {
            case .dailyMaximum:
                if let reminder = maximumReminder(
                    for: goal, entries: entries, now: now, calendar: calendar
                ) {
                    reminders.append(reminder)
                }
            case .dailyMinimum, .weeklyDayMinimum:
                reminders += dailyMinimumReminders(
                    for: goal, entries: entries, now: now, calendar: calendar
                )
            case .weeklyTotal:
                reminders += periodMinimumReminders(
                    for: goal, component: .weekOfYear, count: 4,
                    entries: entries, now: now, calendar: calendar
                )
            case .monthlyTotal:
                reminders += periodMinimumReminders(
                    for: goal, component: .month, count: 3,
                    entries: entries, now: now, calendar: calendar
                )
            case .monthlyCompletionCount:
                // This warning setting is intentionally duration-only. A
                // completion-count goal does not have minutes to compare.
                break
            }
        }

        return Array(reminders.sorted { $0.fireDate < $1.fireDate }.prefix(requestLimit))
    }

    private static func dailyMinimumReminders(
        for goal: HabitGoal,
        entries: [TimeEntry],
        now: Date,
        calendar: Calendar
    ) -> [Reminder] {
        let today = calendar.startOfDay(for: now)
        return (0...7).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  HabitGoalService.isActiveDay(goal, on: day, calendar: calendar),
                  let fireDate = date(on: day, minuteOfDay: goal.warningMinuteOfDay, calendar: calendar),
                  fireDate > now
            else { return nil }
            let current = HabitGoalService.minutes(
                for: goal, on: day, entries: entries, calendar: calendar, now: now
            )
            guard current < goal.targetMinutes else { return nil }
            return minimumReminder(for: goal, current: current, deadline: day, fireDate: fireDate, calendar: calendar)
        }
    }

    private static func periodMinimumReminders(
        for goal: HabitGoal,
        component: Calendar.Component,
        count: Int,
        entries: [TimeEntry],
        now: Date,
        calendar: Calendar
    ) -> [Reminder] {
        (0..<count).compactMap { offset in
            guard let anchor = calendar.date(byAdding: component, value: offset, to: now),
                  let interval = calendar.dateInterval(of: component, for: anchor),
                  let lastDay = calendar.date(byAdding: .day, value: -1, to: interval.end),
                  let fireDate = date(on: lastDay, minuteOfDay: goal.warningMinuteOfDay, calendar: calendar),
                  fireDate > now,
                  HabitGoalService.isWithinDateBounds(goal, on: lastDay, calendar: calendar)
            else { return nil }
            let current = HabitGoalService.minutes(
                for: goal, during: interval, entries: entries, calendar: calendar, now: now
            )
            guard current < goal.targetMinutes else { return nil }
            return minimumReminder(for: goal, current: current, deadline: lastDay, fireDate: fireDate, calendar: calendar)
        }
    }

    private static func minimumReminder(
        for goal: HabitGoal,
        current: Int,
        deadline: Date,
        fireDate: Date,
        calendar: Calendar
    ) -> Reminder {
        let dayKey = PlanCompletion.dayKey(for: deadline, calendar: calendar)
        return Reminder(
            identifier: "\(identifierPrefix)\(goal.id.uuidString).minimum.\(dayKey)",
            kind: .minimum,
            title: "目标还差一点",
            body: "「\(goal.title)」目前 \(current)/\(goal.targetMinutes) 分钟。",
            fireDate: fireDate
        )
    }

    private static func maximumReminder(
        for goal: HabitGoal,
        entries: [TimeEntry],
        now: Date,
        calendar: Calendar
    ) -> Reminder? {
        guard HabitGoalService.isActiveDay(goal, on: now, calendar: calendar) else { return nil }
        let threshold = max(1, goal.targetMinutes - max(1, goal.warningLeadMinutes))
        let current = HabitGoalService.minutes(
            for: goal, on: now, entries: entries, calendar: calendar, now: now
        )
        guard current < goal.targetMinutes else { return nil }

        let fireDate: Date
        if current >= threshold {
            fireDate = now.addingTimeInterval(2)
        } else {
            guard let running = entries.first(where: { $0.endTs == nil }),
                  HabitGoalService.matches(running, goal: goal)
            else { return nil }
            fireDate = now.addingTimeInterval(Double(threshold - current) * 60)
        }
        guard let dayEnd = calendar.dateInterval(of: .day, for: now)?.end, fireDate < dayEnd else { return nil }
        let dayKey = PlanCompletion.dayKey(for: now, calendar: calendar)
        return Reminder(
            identifier: "\(identifierPrefix)\(goal.id.uuidString).maximum.\(dayKey)",
            kind: .maximum,
            title: "接近目标上限",
            body: "「\(goal.title)」已接近 \(goal.targetMinutes) 分钟上限。",
            fireDate: fireDate
        )
    }

    private static func date(on day: Date, minuteOfDay: Int, calendar: Calendar) -> Date? {
        calendar.date(
            bySettingHour: min(23, max(0, minuteOfDay / 60)),
            minute: min(59, max(0, minuteOfDay % 60)),
            second: 0,
            of: day
        )
    }

    static func apply(_ reminders: [Reminder], calendar: Calendar = .current) async {
        guard canUseNotificationCenter else { return }
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(
            withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(identifierPrefix) }
        )
        let delivered = await center.deliveredNotifications()
        let deliveredIDs = Set(delivered.map(\.request.identifier))

        for reminder in reminders where !deliveredIDs.contains(reminder.identifier) {
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = reminder.body
            content.sound = .default
            let trigger = UNCalendarNotificationTrigger(
                dateMatching: calendar.dateComponents(
                    [.year, .month, .day, .hour, .minute, .second], from: reminder.fireDate
                ),
                repeats: false
            )
            try? await center.add(
                UNNotificationRequest(identifier: reminder.identifier, content: content, trigger: trigger)
            )
        }
    }

    /// `UNUserNotificationCenter.current()` asserts when Shared sources run
    /// inside the standalone unit-test bundle rather than an app/extension.
    private static var canUseNotificationCenter: Bool {
        let bundleID = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        let executable = ProcessInfo.processInfo.arguments.first?.lowercased() ?? ""
        return Bundle.main.bundleURL.pathExtension != "xctest"
            && !bundleID.contains("xctest")
            && !executable.contains("xctest")
            && NSClassFromString("XCTestCase") == nil
            && NSClassFromString("XCTest.XCTestCase") == nil
    }
}
