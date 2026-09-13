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
    static func start(
        category: Category,
        in context: ModelContext,
        now: Date = .now,
        onPreviousEntryEnded: (() -> Void)? = nil
    ) -> TimeEntry {
        let running = runningEntries(in: context)
        for running in running {
            running.endTs = now
        }
        let entry = TimeEntry(category: category, startTs: now, endTs: nil, notes: "")
        context.insert(entry)
        try? context.save()
        AppGroup.markDataChanged()
        Task { @MainActor in
            running.forEach { NotionCalendarService.syncActualDuration(for: $0, in: context) }
        }
        if !running.isEmpty { onPreviousEntryEnded?() }
        return entry
    }

    @discardableResult
    static func startContinuingPrevious(
        category: Category,
        in context: ModelContext,
        now: Date = .now,
        onPreviousEntryEnded: (() -> Void)? = nil
    ) -> TimeEntry {
        let running = runningEntries(in: context)
        if !running.isEmpty {
            for entry in running {
                entry.endTs = now
            }
            let entry = TimeEntry(category: category, startTs: now, endTs: nil, notes: "")
            context.insert(entry)
            try? context.save()
            AppGroup.markDataChanged()
            Task { @MainActor in
                running.forEach { NotionCalendarService.syncActualDuration(for: $0, in: context) }
            }
            onPreviousEntryEnded?()
            return entry
        }

        let start = latestClosedEntry(in: context, before: now)?.endTs ?? now
        let entry = TimeEntry(category: category, startTs: min(start, now), endTs: nil, notes: "")
        context.insert(entry)
        try? context.save()
        AppGroup.markDataChanged()
        return entry
    }

    @discardableResult
    static func stop(in context: ModelContext, now: Date = .now) -> Bool {
        let running = runningEntries(in: context)
        guard !running.isEmpty else { return false }
        for entry in running {
            entry.endTs = now
        }
        try? context.save()
        AppGroup.markDataChanged()
        Task { @MainActor in
            running.forEach { NotionCalendarService.syncActualDuration(for: $0, in: context) }
        }
        return true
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
