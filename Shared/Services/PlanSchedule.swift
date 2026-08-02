import Foundation
import SwiftData

/// Resolves what time a recurring plan happens at on a given day, and records
/// moves so that only *future* occurrences shift.
enum PlanSchedule {
    /// Plain-value view of a segment, so the resolution logic stays testable
    /// without a store.
    struct Segment: Equatable {
        let dayKey: Int
        let startMin: Int
        let endMin: Int
    }

    /// The timing in force on `dayKey`: the latest segment that has already
    /// taken effect, or the plan's own base timing when none has.
    ///
    /// Days before every segment keep the base times — that is what stops a
    /// move from rewriting history.
    static func effectiveTimes(
        base: (startMin: Int, endMin: Int),
        segments: [Segment],
        on dayKey: Int
    ) -> (startMin: Int, endMin: Int) {
        let applicable = segments
            .filter { $0.dayKey <= dayKey }
            .max { lhs, rhs in lhs.dayKey < rhs.dayKey }
        guard let applicable else { return base }
        return (applicable.startMin, applicable.endMin)
    }

    /// What a move on `dayKey` should do to the stored schedule.
    enum MoveOutcome: Equatable {
        /// Rewrite the plan's own start/end — used when the move happens on or
        /// before the plan's first day, so there is no history to protect.
        case updateBase
        /// Replace the segment already recorded for this exact day.
        case updateSegment(dayKey: Int)
        /// Add a new segment taking effect from this day.
        case insertSegment(dayKey: Int)
    }

    static func moveOutcome(
        planStartDayKey: Int,
        segments: [Segment],
        movingOn dayKey: Int
    ) -> MoveOutcome {
        if dayKey <= planStartDayKey { return .updateBase }
        if segments.contains(where: { $0.dayKey == dayKey }) {
            return .updateSegment(dayKey: dayKey)
        }
        return .insertSegment(dayKey: dayKey)
    }

    // MARK: - Store-facing

    static func segments(
        for plan: PlanEntry,
        all: [PlanScheduleSegment]
    ) -> [Segment] {
        all.filter { $0.planID == plan.id }
            .map { Segment(dayKey: $0.dayKey, startMin: $0.startMin, endMin: $0.endMin) }
    }

    /// Timing for `plan` on `day`, honouring any recorded moves.
    static func times(
        for plan: PlanEntry,
        on day: Date,
        segments all: [PlanScheduleSegment],
        calendar: Calendar = .current
    ) -> (startMin: Int, endMin: Int) {
        // Only recurring plans have a history worth preserving; a one-off plan
        // simply is its own times.
        guard PlanCompletionService.isRecurring(plan) else {
            return (plan.startMin, plan.endMin)
        }
        return effectiveTimes(
            base: (plan.startMin, plan.endMin),
            segments: segments(for: plan, all: all),
            on: PlanCompletion.dayKey(for: day, calendar: calendar)
        )
    }

    /// Moves `plan` to a new time **from `day` onward**, leaving earlier
    /// occurrences — completed ones especially — where they were.
    static func move(
        _ plan: PlanEntry,
        on day: Date,
        startMin: Int,
        endMin: Int,
        segments all: [PlanScheduleSegment],
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        guard PlanCompletionService.isRecurring(plan) else {
            plan.startMin = startMin
            plan.endMin = endMin
            try? context.save()
            return
        }

        let dayKey = PlanCompletion.dayKey(for: day, calendar: calendar)
        let outcome = moveOutcome(
            planStartDayKey: PlanCompletion.dayKey(for: plan.date, calendar: calendar),
            segments: segments(for: plan, all: all),
            movingOn: dayKey
        )

        switch outcome {
        case .updateBase:
            plan.startMin = startMin
            plan.endMin = endMin
        case .updateSegment:
            for segment in all where segment.planID == plan.id && segment.dayKey == dayKey {
                segment.startMin = startMin
                segment.endMin = endMin
            }
        case .insertSegment:
            context.insert(PlanScheduleSegment(
                planID: plan.id,
                effectiveFrom: day,
                startMin: startMin,
                endMin: endMin,
                calendar: calendar
            ))
        }
        try? context.save()
    }

    /// Drops the schedule history for a plan — used when the plan itself goes
    /// away, so segments cannot outlive it.
    static func deleteSegments(
        for plan: PlanEntry,
        segments all: [PlanScheduleSegment],
        in context: ModelContext
    ) {
        for segment in all where segment.planID == plan.id {
            context.delete(segment)
        }
    }
}
