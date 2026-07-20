import SwiftData
import Foundation

enum DayStats {
    /// Per-category logged milliseconds within the given day (entries clamped to the day's bounds;
    /// a running entry counts up to `now`).
    static func totals(for day: Date, entries: [TimeEntry], now: Date = .now) -> [UUID: Double] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [:] }
        var totals: [UUID: Double] = [:]
        for entry in entries {
            guard let categoryId = entry.category?.id else { continue }
            let end = entry.endTs ?? now
            let clampedStart = max(entry.startTs, dayStart)
            let clampedEnd = min(end, dayEnd)
            let ms = clampedEnd.timeIntervalSince(clampedStart) * 1000
            if ms > 0 {
                totals[categoryId, default: 0] += ms
            }
        }
        return totals
    }
}
