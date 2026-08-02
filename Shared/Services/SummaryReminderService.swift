import Foundation
import UserNotifications

enum SummaryReminderService {
    private static let identifierPrefix = "com.homarr.timelog.daily-summary"

    static func requestAuthorizationAndSchedule() async -> Bool {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            if granted { await scheduleReminders() }
            return granted
        } catch {
            return false
        }
    }

    static func rescheduleIfAuthorized() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }
        await scheduleReminders()
    }

    static func removeReminders() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: DailySummaryKind.allCases.map { identifier(for: $0) }
        )
    }

    private static func scheduleReminders() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: DailySummaryKind.allCases.map { identifier(for: $0) })

        for kind in DailySummaryKind.allCases {
            let minute = DailySummaryPreferences.minute(for: kind)
            let content = UNMutableNotificationContent()
            content.title = kind.title
            content.body = kind == .morning ? "写下今天的开场想法。" : "回顾一下今天发生了什么。"
            content.sound = .default
            let components = DateComponents(hour: minute / 60, minute: minute % 60)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
            try? await center.add(UNNotificationRequest(
                identifier: identifier(for: kind),
                content: content,
                trigger: trigger
            ))
        }
    }

    private static func identifier(for kind: DailySummaryKind) -> String {
        "\(identifierPrefix).\(kind.rawValue)"
    }
}
