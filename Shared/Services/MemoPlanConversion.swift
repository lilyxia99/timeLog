import SwiftData
import Foundation

/// Converts a plain `Memo` (todo) into a **plan** block on the plan track.
///
/// Mirrors `MemoConversion`, which does the same for the *actual* track, but a
/// plan block carries the memo text in its `todo` field rather than in notes.
/// In both paths the memo is consumed — it has become the plan block — so it is
/// deleted rather than left behind as a duplicate todo.
enum MemoPlanConversion {
    /// Default length of a plan block created from a memo, in minutes.
    static func defaultLength(granularity: Int) -> Int {
        max(granularity, 30)
    }

    /// Clamps [start, start + length) into the day, keeping the requested
    /// length whenever the day has room for it.
    static func range(startMin: Int, granularity: Int) -> (start: Int, end: Int) {
        let length = defaultLength(granularity: granularity)
        let start = max(0, min(startMin, 1440 - length))
        return (start, start + length)
    }

    /// The memo takes over an existing plan block: its text becomes that
    /// block's todo. The block's time and category are left untouched.
    static func assign(_ memo: Memo, to plan: PlanEntry, in context: ModelContext) {
        plan.todo = memo.text
        context.delete(memo)
        try? context.save()
    }

    /// Creates a new plan block from `memo` spanning [startMin, endMin), with
    /// the memo text as its todo, then deletes the memo.
    ///
    /// Returns nil when there is no category to assign the block to, in which
    /// case the memo is left untouched — losing a todo with nothing to show for
    /// it would be worse than refusing the drop.
    @discardableResult
    static func convert(
        _ memo: Memo,
        day: Date,
        category: Category?,
        startMin: Int,
        endMin: Int,
        in context: ModelContext
    ) -> PlanEntry? {
        guard let category, endMin > startMin else { return nil }
        let text = memo.text
        let plan = PlanAssignment.commit(
            category: category,
            day: day,
            startMin: startMin,
            endMin: endMin,
            in: context
        )
        plan.todo = text
        context.delete(memo)
        try? context.save()
        return plan
    }
}
