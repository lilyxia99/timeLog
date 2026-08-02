import Foundation
import SwiftData

enum DailySummaryPreferences {
    static let morningMinuteKey = "dailySummaryMorningMinute"
    static let eveningMinuteKey = "dailySummaryEveningMinute"
    static let remindersEnabledKey = "dailySummaryRemindersEnabled"
    static let defaultMorningMinute = 8 * 60
    static let defaultEveningMinute = 22 * 60

    static func minute(for kind: DailySummaryKind, defaults: UserDefaults = .standard) -> Int {
        let key = kind == .morning ? morningMinuteKey : eveningMinuteKey
        guard defaults.object(forKey: key) != nil else {
            return kind == .morning ? defaultMorningMinute : defaultEveningMinute
        }
        return max(0, min(1439, defaults.integer(forKey: key)))
    }

    static func timestamp(
        for summary: DailySummary,
        defaults: UserDefaults = .standard,
        calendar: Calendar = .current
    ) -> Date {
        calendar.startOfDay(for: summary.date)
            .addingTimeInterval(Double(minute(for: summary.kind, defaults: defaults)) * 60)
    }
}

@MainActor
enum DailySummaryStore {
    static func ensureSummaries(on day: Date, in context: ModelContext) {
        let dayStart = Calendar.current.startOfDay(for: day)
        let existing = (try? context.fetch(FetchDescriptor<DailySummary>())) ?? []
        var changed = false
        for kind in DailySummaryKind.allCases where !existing.contains(where: {
            Calendar.current.isDate($0.date, inSameDayAs: dayStart) && $0.kind == kind
        }) {
            context.insert(DailySummary(date: dayStart, kind: kind))
            changed = true
        }
        if changed { try? context.save() }
    }
}
