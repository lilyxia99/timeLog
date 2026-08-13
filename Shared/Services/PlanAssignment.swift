import SwiftData
import Foundation

/// Mirrors LogAssignment's overlap resolution, but for PlanEntry, which
/// stores its own start/end as minutes-since-midnight rather than Dates.
///
/// Note: trimming/splitting a *recurring* plan changes every occurrence of
/// it (there's no per-occurrence override anywhere in the app), matching
/// how editing a recurring plan already behaves elsewhere.
enum PlanAssignment {
    /// A plan paired with the times it actually occupies on a given day.
    ///
    /// A recurring plan that was moved holds its *original* times in
    /// `startMin`/`endMin`; only `PlanSchedule` knows where it sits today.
    /// Everything that reasons about occupancy has to go through this, or it
    /// asks about collisions with a block that is no longer drawn there.
    struct DayPlan {
        let plan: PlanEntry
        let startMin: Int
        let endMin: Int

        var range: (Int, Int) { (startMin, endMin) }
    }

    /// Every plan occurring on `day`, at its effective times for that day.
    static func dayPlans(on day: Date, in context: ModelContext) -> [DayPlan] {
        let all = (try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []
        let segments = (try? context.fetch(FetchDescriptor<PlanScheduleSegment>())) ?? []
        let skipped = (try? context.fetch(FetchDescriptor<PlanSkippedOccurrence>())) ?? []
        return all
            .filter { PlanOccurrenceService.occurs($0, on: day, skipped: skipped) }
            .map { plan in
                let times = PlanSchedule.times(for: plan, on: day, segments: segments)
                return DayPlan(plan: plan, startMin: times.startMin, endMin: times.endMin)
            }
    }

    /// Plans occupying [startMin, endMin) on `day`, judged by where they are
    /// actually drawn that day.
    static func overlappingDayPlans(startMin: Int, endMin: Int, day: Date, in context: ModelContext) -> [DayPlan] {
        dayPlans(on: day, in: context)
            .filter { IntervalMath.overlaps($0.range, (startMin, endMin)) }
    }

    static func overlappingPlans(startMin: Int, endMin: Int, day: Date, in context: ModelContext) -> [PlanEntry] {
        overlappingDayPlans(startMin: startMin, endMin: endMin, day: day, in: context).map(\.plan)
    }

    @discardableResult
    static func commit(category: Category, day: Date, startMin: Int, endMin: Int, in context: ModelContext) -> PlanEntry {
        let dayStart = Calendar.current.startOfDay(for: day)
        for occupied in overlappingDayPlans(startMin: startMin, endMin: endMin, day: day, in: context) {
            resolve(occupied, against: (startMin, endMin), on: day, in: context)
        }

        let newPlan = PlanEntry(category: category, date: dayStart, startMin: startMin, endMin: endMin)
        context.insert(newPlan)
        try? context.save()
        return newPlan
    }

    /// Trims, splits or removes `occupied` so it no longer covers `range`,
    /// working from the times it occupies *on this day*.
    private static func resolve(
        _ occupied: DayPlan,
        against range: (start: Int, end: Int),
        on day: Date,
        in context: ModelContext
    ) {
        let plan = occupied.plan
        let segments = (try? context.fetch(FetchDescriptor<PlanScheduleSegment>())) ?? []

        if occupied.startMin >= range.start && occupied.endMin <= range.end {
            PlanDeletion.delete(plan, in: context)
        } else if occupied.startMin < range.start && occupied.endMin > range.end {
            // Punched through the middle: keep the leading part and spin the
            // trailing part off as its own plan.
            let originalEnd = occupied.endMin
            PlanSchedule.move(plan, on: day, startMin: occupied.startMin, endMin: range.start,
                              segments: segments, in: context)
            context.insert(PlanEntry(
                category: plan.category, date: plan.date, startMin: range.end, endMin: originalEnd,
                todo: plan.todo, done: plan.done, repeatType: plan.repeatType, everyN: plan.everyN,
                weekdayMask: plan.weekdayMask, monthlyDay: plan.monthlyDay,
                monthlyNth: plan.monthlyNth, monthlyWeekday: plan.monthlyWeekday
            ))
        } else if occupied.startMin < range.start {
            PlanSchedule.move(plan, on: day, startMin: occupied.startMin, endMin: range.start,
                              segments: segments, in: context)
        } else if occupied.endMin > range.end {
            PlanSchedule.move(plan, on: day, startMin: range.end, endMin: occupied.endMin,
                              segments: segments, in: context)
        } else {
            PlanDeletion.delete(plan, in: context)
        }
    }

    /// Moves an existing plan to [startMin, endMin), trimming or deleting any
    /// *other* plan it now covers. The moved plan keeps its own todo, repeat
    /// rule and category — only its time changes.
    static func move(planID: UUID, day: Date, startMin: Int, endMin: Int, in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []
        guard let moving = all.first(where: { $0.id == planID }) else { return }

        for occupied in overlappingDayPlans(startMin: startMin, endMin: endMin, day: day, in: context)
        where occupied.plan.id != planID {
            resolve(occupied, against: (startMin, endMin), on: day, in: context)
        }

        // Route through PlanSchedule so a recurring plan only shifts from this
        // day forward instead of rewriting its past occurrences.
        let segments = (try? context.fetch(FetchDescriptor<PlanScheduleSegment>())) ?? []
        PlanSchedule.move(
            moving, on: day, startMin: startMin, endMin: endMin,
            segments: segments, in: context
        )
    }

    /// Moves an existing plan into the requested range but yields to whatever
    /// is already there: the plan lands in the largest still-blank sub-range,
    /// and stays put when the target is fully occupied.
    static func moveIntoGapsOnly(planID: UUID, day: Date, startMin: Int, endMin: Int, in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []
        guard let moving = all.first(where: { $0.id == planID }) else { return }

        // Effective times, so a moved recurring plan is treated as occupying
        // where it is drawn today rather than where it originally sat.
        let occupied = overlappingDayPlans(startMin: startMin, endMin: endMin, day: day, in: context)
            .filter { $0.plan.id != planID }
            .map { (start: $0.startMin, end: $0.endMin) }
        let gaps = IntervalMath.gaps(in: (startMin, endMin), excluding: occupied)
        guard let largest = gaps.filter({ $0.end > $0.start }).max(by: { ($0.end - $0.start) < ($1.end - $1.start) })
        else { return }

        let segments = (try? context.fetch(FetchDescriptor<PlanScheduleSegment>())) ?? []
        PlanSchedule.move(
            moving, on: day, startMin: largest.start, endMin: largest.end,
            segments: segments, in: context
        )
    }

    /// Leaves every overlapping plan untouched and only records the new
    /// category in the still-blank sub-ranges of [startMin, endMin).
    static func commitOnlyGaps(category: Category, day: Date, startMin: Int, endMin: Int, in context: ModelContext) {
        let dayStart = Calendar.current.startOfDay(for: day)
        let occupied = overlappingDayPlans(startMin: startMin, endMin: endMin, day: day, in: context)
            .map { (start: $0.startMin, end: $0.endMin) }
        let gaps = IntervalMath.gaps(in: (startMin, endMin), excluding: occupied)
        for gap in gaps where gap.end > gap.start {
            context.insert(PlanEntry(category: category, date: dayStart, startMin: gap.start, endMin: gap.end))
        }
        try? context.save()
    }
}
