import SwiftData

/// Links a `Memo` (plain todo) to a `TimeEntry` (actual time block).
///
/// Two modes, chosen by the user when they drop/tap-link a todo onto a block:
/// - `link(entry:to:in:)` — link only. The memo stays a plain todo but is now
///   associated with the block (shown as a ✓ badge on the block).
/// - `convertAndOverwrite(entry:with:in:)` — the memo becomes the block's
///   content: its text is folded into the block's notes, the memo is linked,
///   and the memo is marked done so it sorts/hides like a completion.
enum MemoLinking {
    /// Link-only: the memo remains a plain todo, just associated with `entry`.
    static func link(entry: TimeEntry, to memo: Memo, in context: ModelContext) {
        if !entry.linkedMemos.contains(where: { $0.id == memo.id }) {
            entry.linkedMemos.append(memo)
        }
        try? context.save()
    }

    /// Folds the memo's text into the block's notes, links it, and marks it
    /// done (it leaves the active todo list).
    ///
    /// Appends rather than assigns. This used to be `entry.notes = memo.text`,
    /// which silently destroyed whatever was already there — including the todo
    /// text a linked plan had just contributed, which is why linking a plan and
    /// then a memo left the block with no trace of the plan. Reuses
    /// `PlanLinking.appendedNotes`, so re-linking the same memo is a no-op
    /// instead of stacking duplicates.
    static func convertAndOverwrite(entry: TimeEntry, with memo: Memo, in context: ModelContext) {
        if !entry.linkedMemos.contains(where: { $0.id == memo.id }) {
            entry.linkedMemos.append(memo)
        }
        entry.notes = PlanLinking.appendedNotes(entry.notes, adding: memo.text)
        memo.done = true
        try? context.save()
    }
}
