import Foundation
import SwiftData

/// Handles todos that recur on no fixed schedule.
///
/// A regular repeating todo answers "does it happen today?" from a rule. An
/// irregular one has no rule: it happens when the user says it does. So the
/// series is a long-lived `PlanEntry` marked `.irregular`, and each day it was
/// actually done is an `IrregularOccurrence`. Picking the series from the
/// dropdown when creating a todo is what adds today's occurrence.
enum IrregularPlanService {
    static func isIrregular(_ plan: PlanEntry) -> Bool {
        (PlanRepeatType(rawValue: plan.repeatType) ?? .none).isIrregular
    }

    /// Every irregular series, for the picker.
    static func series(in plans: [PlanEntry]) -> [PlanEntry] {
        plans.filter(isIrregular).sorted { lhs, rhs in
            let l = lhs.todo.isEmpty ? (lhs.category?.name ?? "") : lhs.todo
            let r = rhs.todo.isEmpty ? (rhs.category?.name ?? "") : rhs.todo
            return l.localizedStandardCompare(r) == .orderedAscending
        }
    }

    /// Series `plan` may be folded into.
    ///
    /// Empty when `plan` is itself a series: merging one series into another
    /// would silently discard the history of the one being absorbed, and that
    /// history is the whole reason irregular todos exist.
    static func mergeCandidates(for plan: PlanEntry, in plans: [PlanEntry]) -> [PlanEntry] {
        guard !isIrregular(plan) else { return [] }
        return series(in: plans).filter { $0.id != plan.id }
    }

    static func occurrences(
        for plan: PlanEntry,
        all: [IrregularOccurrence]
    ) -> [IrregularOccurrence] {
        all.filter { $0.planID == plan.id }.sorted { $0.date < $1.date }
    }

    /// Whether this series was done on `day`.
    static func occurs(
        _ plan: PlanEntry,
        on day: Date,
        occurrences all: [IrregularOccurrence],
        calendar: Calendar = .current
    ) -> Bool {
        let key = PlanCompletion.dayKey(for: day, calendar: calendar)
        return all.contains { $0.planID == plan.id && $0.dayKey == key }
    }

    /// That day's times, if it happened.
    static func times(
        for plan: PlanEntry,
        on day: Date,
        occurrences all: [IrregularOccurrence],
        calendar: Calendar = .current
    ) -> (startMin: Int, endMin: Int)? {
        let key = PlanCompletion.dayKey(for: day, calendar: calendar)
        guard let match = all.first(where: { $0.planID == plan.id && $0.dayKey == key }) else { return nil }
        return (match.startMin, match.endMin)
    }

    /// Irregular series that happened on `day`, for merging into the day's list.
    static func seriesOccurring(
        on day: Date,
        plans: [PlanEntry],
        occurrences all: [IrregularOccurrence],
        calendar: Calendar = .current
    ) -> [PlanEntry] {
        series(in: plans).filter { occurs($0, on: day, occurrences: all, calendar: calendar) }
    }

    /// Records that `series` is being done on `day`.
    ///
    /// Idempotent: choosing the same series twice for one day updates that
    /// day's times instead of stacking duplicate occurrences.
    @discardableResult
    static func adopt(
        series plan: PlanEntry,
        on day: Date,
        startMin: Int,
        endMin: Int,
        occurrences all: [IrregularOccurrence],
        in context: ModelContext,
        calendar: Calendar = .current
    ) -> IrregularOccurrence {
        let key = PlanCompletion.dayKey(for: day, calendar: calendar)
        if let existing = all.first(where: { $0.planID == plan.id && $0.dayKey == key }) {
            existing.startMin = startMin
            existing.endMin = endMin
            try? context.save()
            return existing
        }
        let occurrence = IrregularOccurrence(
            planID: plan.id, date: day, startMin: startMin, endMin: endMin, calendar: calendar
        )
        context.insert(occurrence)
        try? context.save()
        return occurrence
    }

    /// Turns a freshly created one-off todo into an occurrence of `series`.
    ///
    /// The throwaway plan is deleted rather than kept: the whole point is that
    /// the work belongs to the long-running series, so its time and completions
    /// must accrue there instead of to a new todo that exists for one day.
    static func convert(
        _ draft: PlanEntry,
        into series: PlanEntry,
        on day: Date,
        occurrences all: [IrregularOccurrence],
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        adopt(
            series: series, on: day,
            startMin: draft.startMin, endMin: draft.endMin,
            occurrences: all, in: context, calendar: calendar
        )
        // Any time already logged against the draft follows it to the series.
        let entries = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        for entry in entries where entry.linkedPlanID == draft.id {
            entry.setLinkedPlan(series)
        }
        PlanDeletion.delete(draft, in: context)
        try? context.save()
    }

    /// Stops the series from appearing on `day` without touching its history.
    static func removeOccurrence(
        of plan: PlanEntry,
        on day: Date,
        occurrences all: [IrregularOccurrence],
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        let key = PlanCompletion.dayKey(for: day, calendar: calendar)
        for occurrence in all where occurrence.planID == plan.id && occurrence.dayKey == key {
            context.delete(occurrence)
        }
        try? context.save()
    }

    /// Irregular series have no fixed schedule. Moving a visible block changes
    /// only that day's occurrence, never the series' base time or other days.
    static func moveOccurrence(
        of plan: PlanEntry,
        on day: Date,
        startMin: Int,
        endMin: Int,
        occurrences all: [IrregularOccurrence],
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        _ = adopt(
            series: plan, on: day, startMin: startMin, endMin: endMin,
            occurrences: all, in: context, calendar: calendar
        )
    }

    /// Converts an on-demand series back into a calendar-scheduled todo.
    /// The visible occurrence supplies the new base time; otherwise the time
    /// picker would keep editing an old, invisible base time and appear to do
    /// nothing. Occurrence rows are an implementation detail of the irregular
    /// mode, so remove them once the recurrence rule takes over.
    static func convertToScheduled(
        _ plan: PlanEntry,
        repeatType: PlanRepeatType,
        on day: Date,
        occurrences all: [IrregularOccurrence],
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        let dayKey = PlanCompletion.dayKey(for: day, calendar: calendar)
        if let occurrence = all.first(where: { $0.planID == plan.id && $0.dayKey == dayKey }) {
            plan.startMin = occurrence.startMin
            plan.endMin = occurrence.endMin
        }
        plan.date = calendar.startOfDay(for: day)
        plan.repeatType = repeatType.rawValue
        for occurrence in all where occurrence.planID == plan.id {
            context.delete(occurrence)
        }
        try? context.save()
    }

    /// Cleans up occurrences whose series is gone.
    static func deleteOccurrences(
        for plan: PlanEntry,
        occurrences all: [IrregularOccurrence],
        in context: ModelContext
    ) {
        for occurrence in all where occurrence.planID == plan.id {
            context.delete(occurrence)
        }
    }
}
