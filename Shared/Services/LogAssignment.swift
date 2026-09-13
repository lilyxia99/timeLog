import SwiftData
import Foundation

enum LogAssignment {
    /// Any entry — running or closed — whose time overlaps the given range.
    /// A running entry's effective end is `now`, so it counts as "recorded
    /// time" too and must not be silently clobbered without asking.
    static func overlappingEntries(startTs rangeStart: Date, endTs rangeEnd: Date, in context: ModelContext, now: Date = .now) -> [TimeEntry] {
        let all = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        return all.filter { entry in
            let entryEnd = entry.endTs ?? now
            return entry.startTs < rangeEnd && entryEnd > rangeStart
        }
    }

    /// Overwrites/trims/splits every entry that overlaps [startTs, endTs) and
    /// inserts the new entry in their place.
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
                context.insert(TimeEntry(category: entry.category, linkedPlan: entry.linkedPlan, startTs: endTs, endTs: originalEnd, notes: entry.notes))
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
        publishActualTimeChange()
        return newEntry
    }

    /// Leaves every overlapping entry untouched and instead records the new
    /// category only in the sub-ranges of [startTs, endTs) that are still
    /// blank. Creates zero entries if the range is fully covered already.
    static func commitOnlyGaps(category: Category, startTs: Date, endTs: Date, in context: ModelContext, now: Date = .now) {
        let dayStart = Calendar.current.startOfDay(for: startTs)
        let selection = (
            start: Int(startTs.timeIntervalSince(dayStart) / 60),
            end: Int((endTs.timeIntervalSince(dayStart) / 60).rounded())
        )

        let all = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        let occupied: [(start: Int, end: Int)] = all.compactMap { entry in
            let entryEnd = entry.endTs ?? now
            guard entry.startTs < endTs && entryEnd > startTs else { return nil }
            let s = max(0, Int(entry.startTs.timeIntervalSince(dayStart) / 60))
            let e = min(1440, Int((entryEnd.timeIntervalSince(dayStart) / 60).rounded()))
            return (s, e)
        }

        let gaps = IntervalMath.gaps(in: selection, excluding: occupied)
        for gap in gaps where gap.end > gap.start {
            context.insert(TimeEntry(
                category: category,
                startTs: dayStart.addingTimeInterval(Double(gap.start) * 60),
                endTs: dayStart.addingTimeInterval(Double(gap.end) * 60),
                notes: ""
            ))
        }
        try? context.save()
        publishActualTimeChange()
    }

    /// A manually drawn time block contributes to category-based goals just
    /// like a timer that was stopped. Keep this beside the write so all grid,
    /// overwrite, and memo-conversion routes update the goal widget instead of
    /// relying on each caller to remember a separate refresh.
    private static func publishActualTimeChange() {
        AppGroup.markDataChanged()
        WidgetRefresher.reloadGoalAndMedalWidgets()
    }
}
