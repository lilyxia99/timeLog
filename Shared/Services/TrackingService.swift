import SwiftData
import Foundation

enum TrackingService {
    static func runningEntry(in context: ModelContext) -> TimeEntry? {
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.endTs == nil },
            sortBy: [SortDescriptor<TimeEntry>(\.startTs, order: .reverse)]
        )
        return (try? context.fetch(descriptor))?.first
    }

    private static func runningEntries(in context: ModelContext) -> [TimeEntry] {
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.endTs == nil },
            sortBy: [SortDescriptor<TimeEntry>(\.startTs, order: .reverse)]
        )
        return (try? context.fetch(descriptor)) ?? []
    }

    @discardableResult
    static func start(category: Category, in context: ModelContext, now: Date = .now) -> TimeEntry {
        for running in runningEntries(in: context) {
            running.endTs = now
        }
        let entry = TimeEntry(category: category, startTs: now, endTs: nil, notes: "")
        context.insert(entry)
        try? context.save()
        return entry
    }

    @discardableResult
    static func startContinuingPrevious(category: Category, in context: ModelContext, now: Date = .now) -> TimeEntry {
        let running = runningEntries(in: context)
        if !running.isEmpty {
            for entry in running {
                entry.endTs = now
            }
            let entry = TimeEntry(category: category, startTs: now, endTs: nil, notes: "")
            context.insert(entry)
            try? context.save()
            return entry
        }

        let start = latestClosedEntry(in: context, before: now)?.endTs ?? now
        let entry = TimeEntry(category: category, startTs: min(start, now), endTs: nil, notes: "")
        context.insert(entry)
        try? context.save()
        return entry
    }

    static func stop(in context: ModelContext, now: Date = .now) {
        let running = runningEntries(in: context)
        guard !running.isEmpty else { return }
        for entry in running {
            entry.endTs = now
        }
        try? context.save()
    }

    static func latestClosedEntry(in context: ModelContext, before now: Date = .now) -> TimeEntry? {
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.endTs != nil && $0.startTs <= now },
            sortBy: [SortDescriptor<TimeEntry>(\.startTs, order: .reverse)]
        )
        return (try? context.fetch(descriptor))?.first
    }

    static func remainingMs(for day: Date, in context: ModelContext, now: Date = .now) -> Double {
        let calendar = Calendar.autoupdatingCurrent
        let dayStart = calendar.startOfDay(for: day)
        let dayEnd = endOfDay(for: day, calendar: calendar)
        let clampedNow = min(max(now, dayStart), dayEnd)
        return max(0, dayEnd.timeIntervalSince(clampedNow) * 1000)
    }

    static func endOfDay(
        for day: Date,
        calendar: Calendar = .autoupdatingCurrent
    ) -> Date {
        let dayStart = calendar.startOfDay(for: day)
        return calendar.date(byAdding: .day, value: 1, to: dayStart)
            ?? dayStart.addingTimeInterval(86_400)
    }
}
