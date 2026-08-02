import Foundation

struct MonthAverageStatsResult {
    let totals: [UUID: Double]
    let recordedDayCount: Int
}

enum MonthAverageStats {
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
        var recordedDayStarts = Set<Date>()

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
                    recordedDayStarts.insert(dayStart)
                    if let categoryID = entry.category?.id {
                        summed[categoryID, default: 0] +=
                            segmentEnd.timeIntervalSince(segmentStart) * 1000
                    }
                }
                dayStart = dayEnd
            }
        }

        let recordedDays = recordedDayStarts.count
        guard recordedDays > 0 else {
            return MonthAverageStatsResult(totals: [:], recordedDayCount: 0)
        }
        return MonthAverageStatsResult(
            totals: summed.mapValues { $0 / Double(recordedDays) },
            recordedDayCount: recordedDays
        )
    }
}
