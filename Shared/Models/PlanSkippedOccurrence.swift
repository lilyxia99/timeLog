import Foundation
import SwiftData

/// A one-day exception to an otherwise recurring plan. The plan keeps its
/// shared details and future repeats; only this occurrence is suppressed.
@Model
final class PlanSkippedOccurrence {
    @Attribute(.unique) var id: UUID
    var planID: UUID
    var date: Date
    var dayKey: Int

    init(id: UUID = UUID(), planID: UUID, date: Date, calendar: Calendar = .current) {
        self.id = id
        self.planID = planID
        self.date = calendar.startOfDay(for: date)
        self.dayKey = PlanCompletion.dayKey(for: date, calendar: calendar)
    }
}
