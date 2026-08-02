import Foundation
import SwiftData

/// Splits a closed time entry into two consecutive segments at a chosen point.
enum TimeEntrySplit {
    /// Shortens `entry` so it ends at `splitTs` and inserts a new entry that
    /// covers `splitTs` through the original end. Both segments inherit the
    /// original category and linked plan. The original keeps its notes; the
    /// new segment starts empty so it can be annotated separately.
    ///
    /// - Returns: the newly created entry, or `nil` when the entry is still
    ///   running or the split point is not strictly inside its range.
    static func split(
        entry: TimeEntry,
        at splitTs: Date,
        in context: ModelContext
    ) -> TimeEntry? {
        guard let originalEnd = entry.endTs else { return nil }
        guard splitTs > entry.startTs, splitTs < originalEnd else { return nil }

        let newEntry = TimeEntry(
            category: entry.category,
            linkedPlan: entry.linkedPlan,
            startTs: splitTs,
            endTs: originalEnd,
            notes: ""
        )
        entry.endTs = splitTs
        context.insert(newEntry)
        return newEntry
    }

    /// Default split point: the midpoint of the entry.
    static func midpoint(of entry: TimeEntry) -> Date {
        guard let end = entry.endTs else { return entry.startTs }
        return entry.startTs.addingTimeInterval(end.timeIntervalSince(entry.startTs) / 2)
    }
}
