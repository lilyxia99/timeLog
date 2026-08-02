import Foundation

struct PlanDurationSummary {
    let totalMs: Double
    let activeDayCount: Int

    var averageMs: Double {
        activeDayCount == 0 ? 0 : totalMs / Double(activeDayCount)
    }
}

enum PlanDurationStats {
    static func availablePlans(
        on day: Date,
        plans: [PlanEntry],
        calendar: Calendar = .current
    ) -> [PlanEntry] {
        plans
            .filter { PlanRecurrence.occurs($0, on: day, calendar: calendar) }
            .sorted {
                if $0.startMin == $1.startMin { return $0.todo < $1.todo }
                return $0.startMin < $1.startMin
            }
    }

    static func availableEntries(
        on day: Date,
        entries: [TimeEntry],
        calendar: Calendar = .current,
        now: Date = .now
    ) -> [TimeEntry] {
        let dayStart = calendar.startOfDay(for: day)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        return entries
            .filter { $0.startTs < dayEnd && ($0.endTs ?? now) > dayStart }
            .sorted { $0.startTs < $1.startTs }
    }

    static func linkedEntries(for plan: PlanEntry, entries: [TimeEntry]) -> [TimeEntry] {
        entries
            .filter { $0.linkedPlan?.id == plan.id }
            .sorted { $0.startTs > $1.startTs }
    }

    static func summary(for plan: PlanEntry, entries: [TimeEntry], calendar: Calendar = .current) -> PlanDurationSummary {
        let linked = linkedEntries(for: plan, entries: entries)
        var days: Set<Date> = []
        let total = linked.reduce(0.0) { partial, entry in
            let end = entry.endTs ?? .now
            days.insert(calendar.startOfDay(for: entry.startTs))
            return partial + max(0, end.timeIntervalSince(entry.startTs) * 1000)
        }
        return PlanDurationSummary(totalMs: total, activeDayCount: days.count)
    }

    static func total(for plan: PlanEntry, entries: [TimeEntry], on day: Date, calendar: Calendar = .current) -> Double {
        linkedEntries(for: plan, entries: entries).reduce(0.0) { partial, entry in
            guard calendar.isDate(entry.startTs, inSameDayAs: day) else { return partial }
            let end = entry.endTs ?? .now
            return partial + max(0, end.timeIntervalSince(entry.startTs) * 1000)
        }
    }
}
