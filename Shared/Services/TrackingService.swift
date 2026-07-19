import SwiftData
import Foundation

enum TrackingService {
    static func runningEntry(in context: ModelContext) -> TimeEntry? {
        let descriptor = FetchDescriptor<TimeEntry>(predicate: #Predicate { $0.endTs == nil })
        return (try? context.fetch(descriptor))?.first
    }

    @discardableResult
    static func start(category: Category, in context: ModelContext, now: Date = .now) -> TimeEntry {
        if let running = runningEntry(in: context) {
            running.endTs = now
        }
        let entry = TimeEntry(category: category, startTs: now, endTs: nil, notes: "")
        context.insert(entry)
        try? context.save()
        return entry
    }

    static func stop(in context: ModelContext, now: Date = .now) {
        guard let running = runningEntry(in: context) else { return }
        running.endTs = now
        try? context.save()
    }

    static func remainingMs(for day: Date, in context: ModelContext, now: Date = .now) -> Double {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return 86_400_000 }
        let descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.startTs < dayEnd }
        )
        let entries = (try? context.fetch(descriptor)) ?? []
        let loggedMs = entries.reduce(0.0) { total, entry in
            let effectiveEnd = entry.endTs ?? now
            let clampedStart = max(entry.startTs, dayStart)
            let clampedEnd = min(effectiveEnd, dayEnd)
            return total + max(0, clampedEnd.timeIntervalSince(clampedStart) * 1000)
        }
        return max(0, 86_400_000 - loggedMs)
    }
}
