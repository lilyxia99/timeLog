import SwiftData
import Foundation

@Model
final class PlanEntry {
    @Attribute(.unique) var id: UUID
    var category: Category?
    var date: Date          // anchor day (start of day)
    var startMin: Int       // minutes since midnight
    var endMin: Int
    var todo: String
    var done: Bool
    var repeatType: String  // PlanRepeatType.rawValue
    var everyN: Int
    var weekdayMask: Int    // bit 0 = Monday … bit 6 = Sunday
    var monthlyDay: Int     // 1…31
    var monthlyNth: Int     // 1…5, -1 = last
    var monthlyWeekday: Int // 1 = Monday … 7 = Sunday
    /// Reminders are opt-in per todo. The offset is measured from the
    /// occurrence's scheduled start, not from when the todo was created.
    var reminderEnabled: Bool = false
    var reminderMinutesBefore: Int = 10
    @Relationship(deleteRule: .cascade, inverse: \PlanCompletion.plan)
    var completions: [PlanCompletion] = []

    init(
        id: UUID = UUID(),
        category: Category?,
        date: Date,
        startMin: Int,
        endMin: Int,
        todo: String = "",
        done: Bool = false,
        repeatType: String = PlanRepeatType.none.rawValue,
        everyN: Int = 2,
        weekdayMask: Int = 0,
        monthlyDay: Int = 1,
        monthlyNth: Int = 1,
        monthlyWeekday: Int = 1,
        reminderEnabled: Bool = false,
        reminderMinutesBefore: Int = 10
    ) {
        self.id = id
        self.category = category
        self.date = date
        self.startMin = startMin
        self.endMin = endMin
        self.todo = todo
        self.done = done
        self.repeatType = repeatType
        self.everyN = everyN
        self.weekdayMask = weekdayMask
        self.monthlyDay = monthlyDay
        self.monthlyNth = monthlyNth
        self.monthlyWeekday = monthlyWeekday
        self.reminderEnabled = reminderEnabled
        self.reminderMinutesBefore = reminderMinutesBefore
    }
}

/// Completion belongs to one calendar occurrence of a recurring plan. The
/// plan keeps the shared title/category/time/repeat details; this model keeps
/// checking one day from completing every other occurrence.
@Model
final class PlanCompletion {
    @Attribute(.unique) var id: UUID
    var planID: UUID
    var plan: PlanEntry?
    var date: Date
    var dayKey: Int
    /// Wall-clock moment the box was ticked, as opposed to `date`, which is the
    /// occurrence day it belongs to. Drives "most recently completed first"
    /// ordering. Optional so existing stores migrate without a version bump.
    var completedAt: Date?

    init(
        id: UUID = UUID(),
        plan: PlanEntry,
        date: Date,
        completedAt: Date? = .now,
        calendar: Calendar = .current
    ) {
        self.id = id
        self.planID = plan.id
        self.plan = plan
        self.date = calendar.startOfDay(for: date)
        self.dayKey = Self.dayKey(for: date, calendar: calendar)
        self.completedAt = completedAt
    }

    static func dayKey(for date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }
}
