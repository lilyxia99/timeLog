import Foundation
import SwiftData

/// Bounded reads for the widget extension.
///
/// A widget process gets a fraction of the memory an app does, and every
/// provider here was fetching whole tables — with a few years of recorded time
/// that alone blows the limit, and the extension is killed before it can draw.
/// The result is a blank widget that also refuses to open its edit sheet,
/// because the system never gets a rendered snapshot back.
///
/// Widgets only ever look at a window of days, so the fetch is bounded to that
/// window instead.
enum WidgetFetch {
    /// Entries overlapping `days` back from `now`.
    ///
    /// Filtered on `startTs` alone: a `#Predicate` over an optional `endTs`
    /// cannot be expressed, and the extra day of slack covers an entry that
    /// began just before the window and runs into it.
    static func entries(
        in context: ModelContext,
        days: Int,
        endingAt now: Date = .now,
        calendar: Calendar = .current,
        limit: Int = 5_000
    ) -> [TimeEntry] {
        let start = calendar.date(byAdding: .day, value: -(max(1, days) + 1), to: now)
            ?? now.addingTimeInterval(-Double(days + 1) * 86_400)
        var descriptor = FetchDescriptor<TimeEntry>(
            predicate: #Predicate { $0.startTs >= start },
            // The limit must retain the newest rows. Sorting oldest-first
            // silently dropped recent days once a dense history crossed the
            // cap, which made goal widgets show a run of zeroes.
            sortBy: [SortDescriptor(\.startTs, order: .reverse)]
        )
        // A hard ceiling as well as a date bound: one pathological day of
        // hundreds of entries should still not be able to exhaust the budget.
        descriptor.fetchLimit = max(1, limit)
        // Existing callers expect chronological order.
        return Array(((try? context.fetch(descriptor)) ?? []).reversed())
    }

    /// Plans are few — every day may need any of them, so they are read whole,
    /// but sorted and capped.
    static func plans(in context: ModelContext) -> [PlanEntry] {
        var descriptor = FetchDescriptor<PlanEntry>(sortBy: [SortDescriptor(\.startMin)])
        descriptor.fetchLimit = 2_000
        return (try? context.fetch(descriptor)) ?? []
    }

    /// Completions within the same window the caller reads entries for.
    static func completions(
        in context: ModelContext,
        days: Int,
        endingAt now: Date = .now,
        calendar: Calendar = .current,
        limit: Int = 5_000
    ) -> [PlanCompletion] {
        let start = calendar.date(byAdding: .day, value: -(max(1, days) + 1), to: now)
            ?? now.addingTimeInterval(-Double(days + 1) * 86_400)
        var descriptor = FetchDescriptor<PlanCompletion>(
            predicate: #Predicate { $0.date >= start },
            sortBy: [SortDescriptor(\.date, order: .reverse)]
        )
        descriptor.fetchLimit = max(1, limit)
        return Array(((try? context.fetch(descriptor)) ?? []).reversed())
    }
}
