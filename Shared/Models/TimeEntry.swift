import SwiftData
import Foundation

@Model
final class TimeEntry {
    @Attribute(.unique) var id: UUID
    var category: Category?
    var linkedPlan: PlanEntry?
    /// Plain mirror of `linkedPlan.id`.
    ///
    /// Reading `linkedPlan` after its plan was deleted trips an uncatchable
    /// SwiftData fatal error, so anything that only needs the identity — the
    /// orphan repair, duration stats, backups — reads this instead and never
    /// faults the relationship.
    var linkedPlanID: UUID?
    /// Feed UID of the subscribed task that started this record. Recurring
    /// calendar occurrences share a UID, which lets their detail show total
    /// and average tracked time without changing the remote calendar.
    var linkedSubscribedTodoUID: String?
    /// All plain todos (Memo) linked to this time block. A block may hold
    /// several linked todos, so the count is shown as a ✓ badge on the block.
    /// No explicit `inverse:` keypath is declared — SwiftData infers the
    /// inverse against `Memo.timeBlock` automatically. An explicit keypath
    /// between two models causes a circular-macro resolution error in this
    /// toolchain.
    @Relationship var linkedMemos: [Memo] = []
    var startTs: Date
    var endTs: Date?
    var notes: String

    init(id: UUID = UUID(), category: Category?, linkedPlan: PlanEntry? = nil, linkedMemos: [Memo] = [], linkedSubscribedTodoUID: String? = nil, startTs: Date, endTs: Date? = nil, notes: String = "") {
        self.id = id
        self.category = category
        self.linkedPlan = linkedPlan
        self.linkedPlanID = linkedPlan?.id
        self.linkedSubscribedTodoUID = linkedSubscribedTodoUID
        self.linkedMemos = linkedMemos
        self.startTs = startTs
        self.endTs = endTs
        self.notes = notes
    }

    /// Sets both the relationship and its plain mirror. Always use this rather
    /// than assigning `linkedPlan` directly, or the mirror goes stale and the
    /// orphan repair stops being able to see the link.
    func setLinkedPlan(_ plan: PlanEntry?) {
        linkedPlan = plan
        linkedPlanID = plan?.id
    }

    var isRunning: Bool { endTs == nil }
}

/// A plain todo / memo. Its `timeBlock` relationship is left without an
/// explicit `inverse:` keypath; SwiftData infers the inverse of
/// `TimeEntry.linkedMemos` automatically. Declaring the inverse keypath in
/// source triggered a circular-macro resolution error for this pair.
@Model
final class Memo {
    @Attribute(.unique) var id: UUID
    var date: Date
    var text: String
    var done: Bool
    /// When this was ticked off. Drives ordering inside the completed group:
    /// the most recently completed item sits at its top, so a just-finished
    /// todo lands right below the pending ones rather than at the very bottom.
    /// Optional so existing stores migrate without a版本 bump.
    var completedAt: Date?
    @Relationship var timeBlock: TimeEntry?

    init(
        id: UUID = UUID(),
        date: Date,
        text: String = "",
        done: Bool = false,
        completedAt: Date? = nil,
        timeBlock: TimeEntry? = nil
    ) {
        self.id = id
        self.date = date
        self.text = text
        self.done = done
        self.completedAt = completedAt
        self.timeBlock = timeBlock
    }

    /// Flips `done` and keeps `completedAt` consistent.
    func setDone(_ isDone: Bool, at now: Date = .now) {
        done = isDone
        completedAt = isDone ? now : nil
    }
}
