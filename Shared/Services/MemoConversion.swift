import SwiftData
import Foundation

/// Converts a plain `Memo` into an actual `TimeEntry` (time block).
enum MemoConversion {
    /// Minute at which a new time block should start by default: the end of the
    /// last time block recorded that day (0 if none).
    static func endOfLastBlockMinute(day: Date, in context: ModelContext) -> Int {
        let dayStart = Calendar.current.startOfDay(for: day)
        guard let dayEnd = Calendar.current.date(byAdding: .day, value: 1, to: dayStart) else { return 0 }
        let entries = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        let dayEntries = entries.filter { $0.startTs < dayEnd && ($0.endTs ?? .now) > dayStart }
        let maxEnd = dayEntries.compactMap { entry -> Int in
            let end = entry.endTs ?? .now
            return Int(end.timeIntervalSince(dayStart) / 60)
        }.max()
        return min(1440, max(0, maxEnd ?? 0))
    }

    /// Creates a `TimeEntry` for `memo` spanning [startMin, endMin) on `day`,
    /// copying the memo text into the time block's notes and linking the memo.
    @discardableResult
    static func convert(_ memo: Memo, day: Date, category: Category?, startMin: Int, endMin: Int, in context: ModelContext) -> TimeEntry? {
        guard let category else { return nil }
        let dayStart = Calendar.current.startOfDay(for: day)
        let startTs = dayStart.addingTimeInterval(Double(startMin) * 60)
        let endTs = dayStart.addingTimeInterval(Double(endMin) * 60)
        guard endTs > startTs else { return nil }
        let entry = LogAssignment.commit(category: category, startTs: startTs, endTs: endTs, in: context)
        entry.notes = memo.text
        if !entry.linkedMemos.contains(where: { $0.id == memo.id }) {
            entry.linkedMemos.append(memo)
        }
        try? context.save()
        AppGroup.markDataChanged()
        Task { @MainActor in
            await WidgetRefresher.refreshAllAwaitingActivityUpdate(context: context, now: .now)
        }
        return entry
    }
}
