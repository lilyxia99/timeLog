import Foundation

enum PlanRepeatType: String, CaseIterable {
    case none, daily, everyN, weekly, monthlyDate, monthlyWeekday, irregular

    var label: String {
        switch self {
        case .none: return "不重复"
        case .daily: return "每天"
        case .everyN: return "每N天"
        case .weekly: return "每周"
        case .monthlyDate: return "每月(同日期)"
        case .monthlyWeekday: return "每月(第几周几)"
        case .irregular: return "不定期"
        }
    }

    /// Recurs on no fixed schedule — it appears only on days it was actually
    /// done. Things like 备课 or 背菜: ongoing, but not on a calendar.
    var isIrregular: Bool { self == .irregular }
}

enum PlanRecurrence {
    /// Monday-based weekday: 1 = Monday … 7 = Sunday.
    static func mondayWeekday(_ date: Date, calendar: Calendar = .current) -> Int {
        let wd = calendar.component(.weekday, from: date) // 1 = Sunday … 7 = Saturday
        return wd == 1 ? 7 : wd - 1
    }

    /// 1-based occurrence index of this date's weekday within its month (e.g. 2nd Monday → 2).
    static func nthWeekdayOfMonth(_ date: Date, calendar: Calendar = .current) -> Int {
        (calendar.component(.day, from: date) - 1) / 7 + 1
    }

    static func isLastWeekdayOfMonth(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard let range = calendar.range(of: .day, in: .month, for: date) else { return false }
        return calendar.component(.day, from: date) + 7 > range.count
    }

    static func occurs(_ plan: PlanEntry, on day: Date, calendar: Calendar = .current) -> Bool {
        let target = calendar.startOfDay(for: day)
        let anchor = calendar.startOfDay(for: plan.date)
        guard target >= anchor else { return false }
        let type = PlanRepeatType(rawValue: plan.repeatType) ?? .none

        switch type {
        case .irregular:
            // Never scheduled by the calendar. It shows up only on days it was
            // actually done, which `IrregularOccurrence` records — callers ask
            // `IrregularPlanService` for those days.
            return false
        case .none:
            return target == anchor
        case .daily:
            return true
        case .everyN:
            let n = max(1, plan.everyN)
            let days = calendar.dateComponents([.day], from: anchor, to: target).day ?? 0
            return days % n == 0
        case .weekly:
            let mask = plan.weekdayMask != 0
                ? plan.weekdayMask
                : 1 << (mondayWeekday(anchor, calendar: calendar) - 1)
            return mask & (1 << (mondayWeekday(target, calendar: calendar) - 1)) != 0
        case .monthlyDate:
            return calendar.component(.day, from: target) == plan.monthlyDay
        case .monthlyWeekday:
            guard mondayWeekday(target, calendar: calendar) == plan.monthlyWeekday else { return false }
            if plan.monthlyNth == -1 {
                return isLastWeekdayOfMonth(target, calendar: calendar)
            }
            return nthWeekdayOfMonth(target, calendar: calendar) == plan.monthlyNth
        }
    }
}
