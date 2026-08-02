import Foundation
import SwiftData

/// A time change applied to a recurring plan **from one day onward**.
///
/// Moving a recurring todo used to rewrite `startMin`/`endMin` on the plan
/// itself, which retroactively moved every past occurrence too — including ones
/// already completed. Instead each move records a segment here, so the plan
/// keeps a history of "from this date, it happens at this time".
///
/// Crucially this is not a second todo: there is still exactly one `PlanEntry`,
/// so completions, linked time blocks and duration stats all stay attached to
/// it and it never appears twice in a list.
@Model
final class PlanScheduleSegment {
    @Attribute(.unique) var id: UUID
    var planID: UUID
    /// First day this timing applies to (start of day).
    var effectiveFrom: Date
    var dayKey: Int
    var startMin: Int
    var endMin: Int

    init(
        id: UUID = UUID(),
        planID: UUID,
        effectiveFrom: Date,
        startMin: Int,
        endMin: Int,
        calendar: Calendar = .current
    ) {
        self.id = id
        self.planID = planID
        self.effectiveFrom = calendar.startOfDay(for: effectiveFrom)
        self.dayKey = PlanCompletion.dayKey(for: effectiveFrom, calendar: calendar)
        self.startMin = startMin
        self.endMin = endMin
    }
}
