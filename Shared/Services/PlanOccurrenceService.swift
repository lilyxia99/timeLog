import Foundation

/// Adds per-day deletion exceptions on top of the recurrence rule.
enum PlanOccurrenceService {
    static func occurs(
        _ plan: PlanEntry,
        on day: Date,
        skipped: [PlanSkippedOccurrence],
        calendar: Calendar = .current
    ) -> Bool {
        guard PlanRecurrence.occurs(plan, on: day, calendar: calendar) else { return false }
        let key = PlanCompletion.dayKey(for: day, calendar: calendar)
        return !skipped.contains { $0.planID == plan.id && $0.dayKey == key }
    }
}
