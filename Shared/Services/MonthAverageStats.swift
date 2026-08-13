import Foundation

struct MonthAverageStatsResult {
    let totals: [UUID: Double]
    let recordedDayCount: Int
    let calculatedAt: Date?

    init(totals: [UUID: Double], recordedDayCount: Int, calculatedAt: Date? = nil) {
        self.totals = totals
        self.recordedDayCount = recordedDayCount
        self.calculatedAt = calculatedAt
    }
}

enum MonthAverageStats {
    private static let cacheKey = "monthAverageStatsCacheV1"

    private struct CachedResult: Codable {
        var monthKey: String
        var totals: [String: Double]
        var dayCount: Int
        var calculatedAt: Date
    }

    static func cached(monthContaining date: Date, calendar: Calendar = .current) -> MonthAverageStatsResult? {
        guard let data = UserDefaults(suiteName: AppGroup.id)?.data(forKey: cacheKey),
              let cached = try? JSONDecoder().decode(CachedResult.self, from: data),
              cached.monthKey == monthKey(for: date, calendar: calendar)
        else { return nil }
        return MonthAverageStatsResult(
            totals: Dictionary(uniqueKeysWithValues: cached.totals.compactMap { key, value in UUID(uuidString: key).map { ($0, value) } }),
            recordedDayCount: cached.dayCount,
            calculatedAt: cached.calculatedAt
        )
    }

    /// Intentionally manual: this scans the month once and persists the result.
    /// Normal Stats rendering reads that saved snapshot instead of recalculating.
    @discardableResult
    static func recalculateAndCache(
        monthContaining date: Date,
        entries: [TimeEntry],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> MonthAverageStatsResult {
        let result = calculate(monthContaining: date, entries: entries, now: now, calendar: calendar)
        let cached = CachedResult(
            monthKey: monthKey(for: date, calendar: calendar),
            totals: Dictionary(uniqueKeysWithValues: result.totals.map { ($0.key.uuidString, $0.value) }),
            dayCount: result.recordedDayCount,
            calculatedAt: now
        )
        UserDefaults(suiteName: AppGroup.id)?.set(try? JSONEncoder().encode(cached), forKey: cacheKey)
        return MonthAverageStatsResult(totals: result.totals, recordedDayCount: result.recordedDayCount, calculatedAt: now)
    }

    private static func monthKey(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)"
    }

    static func calculate(
        monthContaining date: Date,
        entries: [TimeEntry],
        now: Date = .now,
        calendar: Calendar = .current
    ) -> MonthAverageStatsResult {
        guard let monthInterval = calendar.dateInterval(of: .month, for: date) else {
            return MonthAverageStatsResult(totals: [:], recordedDayCount: 0)
        }

        var summed: [UUID: Double] = [:]

        // Walk only entries that overlap this month. Each entry is split at
        // calendar-day boundaries once, avoiding the previous days × entries
        // repeated scan.
        for entry in entries {
            let clippedStart = max(entry.startTs, monthInterval.start)
            let clippedEnd = min(entry.endTs ?? now, monthInterval.end)
            guard clippedEnd > clippedStart else { continue }

            var dayStart = calendar.startOfDay(for: clippedStart)
            while dayStart < clippedEnd {
                guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else {
                    break
                }
                let segmentStart = max(clippedStart, dayStart)
                let segmentEnd = min(clippedEnd, dayEnd)
                if segmentEnd > segmentStart {
                    if let categoryID = entry.category?.id {
                        summed[categoryID, default: 0] +=
                            segmentEnd.timeIntervalSince(segmentStart) * 1000
                    }
                }
                dayStart = dayEnd
            }
        }

        // A month average is deliberately divided by every calendar day, not
        // just days with a record. This makes missing days visible rather than
        // silently inflating the average.
        let allDays = calendar.range(of: .day, in: .month, for: date)?.count ?? 0
        guard allDays > 0 else { return MonthAverageStatsResult(totals: [:], recordedDayCount: 0) }
        return MonthAverageStatsResult(
            totals: summed.mapValues { $0 / Double(allDays) },
            recordedDayCount: allDays
        )
    }
}
