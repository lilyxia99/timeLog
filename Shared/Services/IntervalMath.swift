import Foundation

/// Pure half-open integer interval math shared by TimeEntry (minutes-since-
/// midnight of a given day) and PlanEntry (native startMin/endMin) overlap
/// resolution, so both can enforce "no overlap without asking" the same way.
enum IntervalMath {
    static func overlaps(_ a: (start: Int, end: Int), _ b: (start: Int, end: Int)) -> Bool {
        a.start < b.end && a.end > b.start
    }

    /// The sub-ranges of `range` not covered by any interval in `intervals`.
    /// Order-preserving, left to right.
    static func gaps(
        in range: (start: Int, end: Int),
        excluding intervals: [(start: Int, end: Int)]
    ) -> [(start: Int, end: Int)] {
        let relevant = intervals
            .filter { overlaps($0, range) }
            .sorted { $0.start < $1.start }

        var result: [(start: Int, end: Int)] = []
        var cursor = range.start
        for interval in relevant {
            let s = max(interval.start, range.start)
            let e = min(interval.end, range.end)
            if s > cursor {
                result.append((cursor, s))
            }
            cursor = max(cursor, e)
        }
        if cursor < range.end {
            result.append((cursor, range.end))
        }
        return result
    }
}
