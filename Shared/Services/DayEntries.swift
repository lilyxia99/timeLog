import Foundation

enum DayGapOrEntry: Identifiable {
    case gap(start: Date, end: Date)
    case entry(TimeEntry)

    var id: String {
        switch self {
        case .gap(let start, let end): return "gap-\(start.timeIntervalSince1970)-\(end.timeIntervalSince1970)"
        case .entry(let entry): return "entry-\(entry.id.uuidString)"
        }
    }
}

enum DayEntries {
    static func rows(for day: Date, entries: [TimeEntry], now: Date = .now) -> [DayGapOrEntry] {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let sorted = entries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? now) > dayStart }
            .sorted { $0.startTs < $1.startTs }

        guard !sorted.isEmpty else { return [] }

        var rows: [DayGapOrEntry] = []
        var cursor = dayStart
        for entry in sorted {
            if entry.startTs > cursor {
                rows.append(.gap(start: cursor, end: entry.startTs))
            }
            rows.append(.entry(entry))
            cursor = entry.endTs ?? min(now, dayEnd)
            if entry.endTs == nil { break } // running entry: nothing follows today
        }
        if let last = sorted.last, last.endTs != nil, cursor < min(now, dayEnd), isSameCalendarDay(day, now) {
            rows.append(.gap(start: cursor, end: min(now, dayEnd)))
        }
        return rows
    }

    private static func isSameCalendarDay(_ a: Date, _ b: Date) -> Bool {
        Calendar.current.isDate(a, inSameDayAs: b)
    }
}
