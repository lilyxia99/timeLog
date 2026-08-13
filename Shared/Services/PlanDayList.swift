import Foundation

/// The one answer to "which todos exist on this day".
///
/// This used to be written out at each call site, and the todo widget's copy
/// was the odd one out: it asked `PlanRecurrence.occurs` directly, which knows
/// nothing about "delete just today", so a deleted occurrence stayed on the
/// Home Screen and could still be ticked off. Anything that lists a day's plans
/// should come through here.
enum PlanDayList {
    static func plans(
        on day: Date,
        plans: [PlanEntry],
        skipped: [PlanSkippedOccurrence],
        irregular: [IrregularOccurrence],
        calendar: Calendar = .current
    ) -> [PlanEntry] {
        let scheduled = plans.filter {
            PlanOccurrenceService.occurs($0, on: day, skipped: skipped, calendar: calendar)
        }
        // Irregular series follow no rule, so they are merged in from the days
        // they were actually recorded on.
        let series = IrregularPlanService.seriesOccurring(
            on: day, plans: plans, occurrences: irregular, calendar: calendar
        )
        var seen = Set<UUID>()
        return (scheduled + series).filter { seen.insert($0.id).inserted }
    }

    /// Same list, ordered the way every surface shows it: by start time.
    static func sortedPlans(
        on day: Date,
        plans: [PlanEntry],
        skipped: [PlanSkippedOccurrence],
        irregular: [IrregularOccurrence],
        calendar: Calendar = .current
    ) -> [PlanEntry] {
        self.plans(
            on: day, plans: plans, skipped: skipped, irregular: irregular, calendar: calendar
        )
        .sorted { $0.startMin < $1.startMin }
    }
}
