import Foundation
import SwiftData

enum PlanCompletionService {
    static func isRecurring(_ plan: PlanEntry) -> Bool {
        (PlanRepeatType(rawValue: plan.repeatType) ?? .none) != .none
    }

    static func isDone(
        _ plan: PlanEntry,
        on day: Date,
        completions: [PlanCompletion],
        calendar: Calendar = .current
    ) -> Bool {
        guard isRecurring(plan) else { return plan.done }
        let dayKey = PlanCompletion.dayKey(for: day, calendar: calendar)
        return completions.contains {
            $0.planID == plan.id && $0.dayKey == dayKey
        }
    }

    static func completedDates(
        for plan: PlanEntry,
        completions: [PlanCompletion],
        calendar: Calendar = .current
    ) -> [Date] {
        completions
            .filter { $0.planID == plan.id }
            .map { calendar.startOfDay(for: $0.date) }
            .sorted(by: >)
    }

    @MainActor
    static func setDone(
        _ done: Bool,
        for plan: PlanEntry,
        on day: Date,
        completions: [PlanCompletion],
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        guard isRecurring(plan) else {
            plan.done = done
            try? context.save()
            publishCompletionChange()
            if plan.reminderEnabled {
                Task { await PlanReminderService.rescheduleIfAuthorized(in: context) }
            }
            return
        }

        // The old field is meaningful only for one-off plans. Clear it so an
        // old global completion cannot leak into future recurring days.
        plan.done = false
        let occurrenceDay = calendar.startOfDay(for: day)
        let dayKey = PlanCompletion.dayKey(for: occurrenceDay, calendar: calendar)
        let matches = completions.filter {
            $0.planID == plan.id && $0.dayKey == dayKey
        }
        if done {
            if matches.isEmpty {
                context.insert(PlanCompletion(
                    plan: plan,
                    date: occurrenceDay,
                    calendar: calendar
                ))
            }
        } else {
            for completion in matches { context.delete(completion) }
        }
        try? context.save()
        publishCompletionChange()
        if plan.reminderEnabled {
            Task { await PlanReminderService.rescheduleIfAuthorized(in: context) }
        }
    }

    /// Completion-count goals and medals read these records directly. Keep the
    /// notification beside the write so checking a task off from any screen —
    /// including the widget — cannot leave a goal widget on an old score.
    @MainActor
    private static func publishCompletionChange() {
        AppGroup.markDataChanged()
        WidgetRefresher.reloadGoalAndMedalWidgets()
    }

    /// When this plan's occurrence on `day` was ticked off, if it was.
    /// One-off plans predate per-occurrence records and report nil.
    static func completionDate(
        for plan: PlanEntry,
        on day: Date,
        completions: [PlanCompletion],
        calendar: Calendar = .current
    ) -> Date? {
        let dayKey = PlanCompletion.dayKey(for: day, calendar: calendar)
        return completions
            .first { $0.planID == plan.id && $0.dayKey == dayKey }?
            .completedAt
    }

    static func activeOccurrenceDay(
        for plan: PlanEntry,
        today: Date,
        completions: [PlanCompletion],
        skipped: [PlanSkippedOccurrence] = [],
        calendar: Calendar = .current
    ) -> Date {
        let today = calendar.startOfDay(for: today)
        let anchor = calendar.startOfDay(for: plan.date)

        if today >= anchor,
           PlanOccurrenceService.occurs(plan, on: today, skipped: skipped, calendar: calendar),
           !isDone(plan, on: today, completions: completions, calendar: calendar) {
            return today
        }

        let searchBase: Date
        if today < anchor {
            searchBase = calendar.date(byAdding: .day, value: -1, to: anchor) ?? anchor
        } else {
            searchBase = today
        }
        var base = searchBase
        for _ in 0..<3_660 {
            guard let next = nextOccurrence(after: base, for: plan, skipped: skipped, calendar: calendar) else { break }
            if !isDone(plan, on: next, completions: completions, calendar: calendar) {
                return next
            }
            base = next
        }
        return max(today, anchor)
    }

    static func nextOccurrence(
        after day: Date,
        for plan: PlanEntry,
        skipped: [PlanSkippedOccurrence] = [],
        calendar: Calendar = .current
    ) -> Date? {
        var candidate = calendar.startOfDay(for: day)
        for _ in 0..<3_660 {
            guard let next = calendar.date(byAdding: .day, value: 1, to: candidate) else { return nil }
            candidate = next
            if PlanOccurrenceService.occurs(plan, on: candidate, skipped: skipped, calendar: calendar) {
                return candidate
            }
        }
        return nil
    }

    @MainActor
    static func migrateLegacyRecurringDone(
        in context: ModelContext,
        today: Date = .now,
        calendar: Calendar = .current
    ) {
        let plans = (try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []
        let completions = (try? context.fetch(FetchDescriptor<PlanCompletion>())) ?? []
        var changed = false

        for plan in plans where isRecurring(plan) && plan.done {
            if completedDates(for: plan, completions: completions, calendar: calendar).isEmpty,
               let occurrence = mostRecentOccurrence(
                   onOrBefore: today,
                   for: plan,
                   calendar: calendar
               ) {
                context.insert(PlanCompletion(
                    plan: plan,
                    date: occurrence,
                    calendar: calendar
                ))
            }
            plan.done = false
            changed = true
        }

        if changed { try? context.save() }
    }

    private static func mostRecentOccurrence(
        onOrBefore day: Date,
        for plan: PlanEntry,
        calendar: Calendar
    ) -> Date? {
        let anchor = calendar.startOfDay(for: plan.date)
        var candidate = calendar.startOfDay(for: day)
        for _ in 0..<3_660 where candidate >= anchor {
            if PlanRecurrence.occurs(plan, on: candidate, calendar: calendar) {
                return candidate
            }
            guard let previous = calendar.date(byAdding: .day, value: -1, to: candidate) else { return nil }
            candidate = previous
        }
        return nil
    }
}
