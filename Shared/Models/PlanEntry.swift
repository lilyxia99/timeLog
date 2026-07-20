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
        monthlyWeekday: Int = 1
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
    }
}

@Model
final class Memo {
    @Attribute(.unique) var id: UUID
    var date: Date
    var text: String
    var done: Bool

    init(id: UUID = UUID(), date: Date, text: String = "", done: Bool = false) {
        self.id = id
        self.date = date
        self.text = text
        self.done = done
    }
}
