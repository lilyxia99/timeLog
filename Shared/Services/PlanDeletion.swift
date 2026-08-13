import Foundation
import SwiftData

/// The only safe way to remove a `PlanEntry`.
///
/// Several models point at a plan — `PlanCompletion.plan`, `TimeEntry.linkedPlan`
/// and `PlanScheduleSegment.planID` — and none of them declares an inverse or a
/// delete rule, so a bare `context.delete(plan)` leaves those references
/// dangling. Reading one afterwards trips SwiftData's
/// "model instance was invalidated because its backing data could no longer be
/// found" fatal error, which cannot be caught: the app simply dies, and keeps
/// dying every time that screen is opened.
///
/// Detaching every reference *before* deleting is what prevents that.
enum PlanDeletion {
    /// Removes `plan` and everything that referenced it.
    static func delete(
        _ plan: PlanEntry,
        in context: ModelContext
    ) {
        let planID = plan.id

        // 1. Time blocks that pointed at this plan lose the link (the block
        //    itself is the user's data and must survive).
        let entries = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        for entry in entries where entry.linkedPlanID == planID {
            entry.linkedPlan = nil
            entry.linkedPlanID = nil
        }

        // 2. Per-occurrence completion records are meaningless without the plan.
        let completions = (try? context.fetch(FetchDescriptor<PlanCompletion>())) ?? []
        for completion in completions where completion.planID == planID {
            completion.plan = nil
            context.delete(completion)
        }

        // 3. So is its schedule history.
        let segments = (try? context.fetch(FetchDescriptor<PlanScheduleSegment>())) ?? []
        for segment in segments where segment.planID == planID {
            context.delete(segment)
        }

        // 4. And, for an irregular series, the days it happened.
        let occurrences = (try? context.fetch(FetchDescriptor<IrregularOccurrence>())) ?? []
        for occurrence in occurrences where occurrence.planID == planID {
            context.delete(occurrence)
        }

        let skipped = (try? context.fetch(FetchDescriptor<PlanSkippedOccurrence>())) ?? []
        for occurrence in skipped where occurrence.planID == planID {
            context.delete(occurrence)
        }

        context.delete(plan)
    }

    /// Removes only `day` from a repeating series. An irregular series owns
    /// explicit occurrences, while a rule-based series needs a persisted
    /// exception so its next scheduled day remains intact.
    static func deleteOccurrence(_ plan: PlanEntry, on day: Date, in context: ModelContext) {
        let type = PlanRepeatType(rawValue: plan.repeatType) ?? .none
        if type == .irregular {
            let all = (try? context.fetch(FetchDescriptor<IrregularOccurrence>())) ?? []
            IrregularPlanService.removeOccurrence(of: plan, on: day, occurrences: all, in: context)
            return
        }
        guard type != .none else {
            delete(plan, in: context)
            try? context.save()
            return
        }

        let key = PlanCompletion.dayKey(for: day)
        let skipped = (try? context.fetch(FetchDescriptor<PlanSkippedOccurrence>())) ?? []
        if !skipped.contains(where: { $0.planID == plan.id && $0.dayKey == key }) {
            context.insert(PlanSkippedOccurrence(planID: plan.id, date: day))
        }
        // A deleted occurrence cannot remain in the completed-history group.
        let completions = (try? context.fetch(FetchDescriptor<PlanCompletion>())) ?? []
        for completion in completions where completion.planID == plan.id && completion.dayKey == key {
            context.delete(completion)
        }
        try? context.save()
    }

    /// Repairs a store that already contains references to plans deleted before
    /// `delete(_:in:)` existed. Safe to run on every launch: it only ever looks
    /// at plain `UUID` fields, never at a relationship that might be dangling.
    ///
    /// - Returns: how many orphaned rows were cleaned up.
    @discardableResult
    static func pruneOrphans(in context: ModelContext) -> Int {
        let livePlanIDs = Set(((try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []).map(\.id))
        var removed = 0

        let completions = (try? context.fetch(FetchDescriptor<PlanCompletion>())) ?? []
        for completion in completions where !livePlanIDs.contains(completion.planID) {
            // Clear the relationship first so nothing faults the missing row.
            completion.plan = nil
            context.delete(completion)
            removed += 1
        }

        let segments = (try? context.fetch(FetchDescriptor<PlanScheduleSegment>())) ?? []
        for segment in segments where !livePlanIDs.contains(segment.planID) {
            context.delete(segment)
            removed += 1
        }

        let occurrences = (try? context.fetch(FetchDescriptor<IrregularOccurrence>())) ?? []
        for occurrence in occurrences where !livePlanIDs.contains(occurrence.planID) {
            context.delete(occurrence)
            removed += 1
        }

        let skipped = (try? context.fetch(FetchDescriptor<PlanSkippedOccurrence>())) ?? []
        for occurrence in skipped where !livePlanIDs.contains(occurrence.planID) {
            context.delete(occurrence)
            removed += 1
        }

        let entries = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        for entry in entries {
            guard let linkedID = entry.linkedPlanID, !livePlanIDs.contains(linkedID) else { continue }
            entry.linkedPlan = nil
            entry.linkedPlanID = nil
            removed += 1
        }

        if removed > 0 { try? context.save() }
        return removed
    }

    /// Records the mirror for a link made before `linkedPlanID` existed.
    ///
    /// Deliberately *not* a bulk backfill: filling the mirror for legacy rows
    /// would mean reading `linkedPlan` on every entry, and reading it on a row
    /// whose plan is already gone is precisely the crash being fixed. Legacy
    /// links instead pick up their mirror the next time they are set, while
    /// `delete(_:in:)` guarantees no *new* dangling references appear.
    static func rememberLink(_ entry: TimeEntry, planID: UUID?) {
        entry.linkedPlanID = planID
    }
}
