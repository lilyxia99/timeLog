import Foundation
import SwiftData

/// One day an irregular todo actually happened, with that day's times.
///
/// Irregular todos (备课, 背菜 …) have no schedule, so there is nothing for
/// `PlanRecurrence` to compute. Instead each time the user says "today I'm
/// doing this one", an occurrence is recorded here — that is what makes the
/// series show up on that day, and what the long-run averages are counted over.
@Model
final class IrregularOccurrence {
    @Attribute(.unique) var id: UUID
    /// The irregular `PlanEntry` this belongs to.
    var planID: UUID
    var date: Date
    var dayKey: Int
    var startMin: Int
    var endMin: Int

    init(
        id: UUID = UUID(),
        planID: UUID,
        date: Date,
        startMin: Int,
        endMin: Int,
        calendar: Calendar = .current
    ) {
        self.id = id
        self.planID = planID
        self.date = calendar.startOfDay(for: date)
        self.dayKey = PlanCompletion.dayKey(for: date, calendar: calendar)
        self.startMin = startMin
        self.endMin = endMin
    }
}
