import SwiftData
import Foundation

enum LogAssignment {
    static func overlappingClosedEntries(startTs rangeStart: Date, endTs rangeEnd: Date, in context: ModelContext) -> [TimeEntry] {
        let all = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        return all.filter { entry in
            guard let entryEnd = entry.endTs else { return false }
            return entry.startTs < rangeEnd && entryEnd > rangeStart
        }
    }

    @discardableResult
    static func commit(category: Category, startTs: Date, endTs: Date, in context: ModelContext, now: Date = .now) -> TimeEntry {
        let all = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        for entry in all {
            let entryEnd = entry.endTs ?? now

            if entry.endTs == nil && entry.startTs >= startTs && entry.startTs < endTs {
                context.delete(entry)
                continue
            }

            guard entry.startTs < endTs && entryEnd > startTs else { continue }

            if entry.startTs >= startTs && entryEnd <= endTs {
                context.delete(entry)
            } else if entry.startTs < startTs && entryEnd > endTs {
                let originalEnd = entry.endTs
                entry.endTs = startTs
                context.insert(TimeEntry(category: entry.category, startTs: endTs, endTs: originalEnd, notes: entry.notes))
            } else if entry.startTs < startTs {
                entry.endTs = startTs
            } else if entryEnd > endTs {
                entry.startTs = endTs
            } else {
                context.delete(entry)
            }
        }

        let newEntry = TimeEntry(category: category, startTs: startTs, endTs: endTs, notes: "")
        context.insert(newEntry)
        try? context.save()
        return newEntry
    }
}
