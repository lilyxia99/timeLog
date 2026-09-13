import Foundation

/// Builds the history behind a goal: one value per period, next to the target
/// that applied then.
///
/// The goal cards answer "am I on track today?". A trend answers "is this
/// habit actually going anywhere?", which needs the same numbers computed
/// backwards over a window — and bucketed by the unit the goal is written in,
/// so a monthly goal doesn't get charted as 30 mostly-empty days.
enum HabitGoalTrend {
    enum Granularity: Equatable {
        case day, week, month

        var component: Calendar.Component {
            switch self {
            case .day: return .day
            case .week: return .weekOfYear
            case .month: return .month
            }
        }

        /// How a bucket is labelled on the axis.
        var format: Date.FormatStyle {
            switch self {
            case .day, .week: return .dateTime.month(.defaultDigits).day()
            case .month: return .dateTime.year(.twoDigits).month(.defaultDigits)
            }
        }
    }

    struct Point: Equatable, Identifiable {
        /// Start of the bucket; also its identity on the chart.
        let start: Date
        /// Minutes, or completions for a count goal.
        let value: Int
        let target: Int
        let met: Bool

        var id: Date { start }
    }

    /// A count goal is measured in completions, everything else in minutes.
    static func countsCompletions(_ goal: HabitGoal) -> Bool {
        goal.kind == .monthlyCompletionCount
    }

    static func granularity(for goal: HabitGoal) -> Granularity {
        switch goal.kind {
        case .dailyMinimum, .dailyMaximum, .weeklyDayMinimum:
            return .day
        case .weeklyTotal:
            return .week
        case .monthlyTotal:
            return .month
        case .monthlyCompletionCount:
            switch goal.completionPeriod {
            case .day: return .day
            case .week: return .week
            case .month: return .month
            }
        }
    }

    /// Oldest-first series of `buckets` periods ending with the one containing
    /// `day`.
    ///
    /// Buckets a `weeklyDayMinimum` goal doesn't apply to are dropped rather
    /// than charted as zero — an off day is not a missed day.
    static func series(
        for goal: HabitGoal,
        endingAt day: Date = .now,
        buckets: Int = 14,
        entries: [TimeEntry],
        plans: [PlanEntry] = [],
        completions: [PlanCompletion] = [],
        calendar: Calendar = .current
    ) -> [Point] {
        let unit = granularity(for: goal)
        guard let current = calendar.dateInterval(of: unit.component, for: day) else { return [] }

        // Narrow the entries once instead of rescanning the whole store for
        // every bucket: a 400-bucket medal lookup over a few years of records
        // was doing that work 400 times over, which is what made the widget
        // reload after each tap so heavy.
        let windowStart = calendar.date(
            byAdding: unit.component, value: -max(1, buckets), to: current.start
        ) ?? .distantPast
        let relevantEntries = countsCompletions(goal) ? [] : entries.filter { entry in
            (entry.endTs ?? .now) > windowStart && entry.startTs < current.end
        }

        return (0..<max(1, buckets)).reversed().compactMap { offset -> Point? in
            guard let anchor = calendar.date(
                byAdding: unit.component, value: -offset, to: current.start
            ), let range = calendar.dateInterval(of: unit.component, for: anchor)
            else { return nil }

            if unit == .day, !isActiveDay(goal, on: range.start, calendar: calendar) { return nil }
            guard overlapsBounds(goal, range: range, calendar: calendar) else { return nil }

            let value: Int
            if countsCompletions(goal) {
                value = HabitGoalService.completionCount(
                    for: goal, during: range, plans: plans, completions: completions, calendar: calendar
                )
            } else {
                value = HabitGoalService.minutes(
                    for: goal, during: range, entries: relevantEntries, calendar: calendar
                )
            }
            return Point(
                start: range.start,
                value: value,
                target: goal.targetMinutes,
                met: goal.kind == .dailyMaximum
                    ? value <= goal.targetMinutes
                    : value >= goal.targetMinutes
            )
        }
    }

    /// True when any part of `range` falls inside the goal's start/end dates.
    private static func overlapsBounds(
        _ goal: HabitGoal, range: DateInterval, calendar: Calendar
    ) -> Bool {
        if let end = goal.endDate, range.start > calendar.startOfDay(for: end) { return false }
        if let start = goal.startDate {
            let startDay = calendar.startOfDay(for: start)
            if range.end <= startDay { return false }
        }
        return true
    }

    private static func isActiveDay(_ goal: HabitGoal, on day: Date, calendar: Calendar) -> Bool {
        guard goal.kind == .weeklyDayMinimum else { return true }
        let weekday = PlanRecurrence.mondayWeekday(day, calendar: calendar)
        return goal.weekdayMask & (1 << (weekday - 1)) != 0
    }

    struct Summary: Equatable {
        let average: Int
        let best: Int
        let metCount: Int
        let total: Int
        /// How many periods in a row, counting back from the newest, were met.
        let streak: Int
    }

    static func summary(_ points: [Point]) -> Summary {
        guard !points.isEmpty else {
            return Summary(average: 0, best: 0, metCount: 0, total: 0, streak: 0)
        }
        var streak = 0
        for point in points.reversed() {
            guard point.met else { break }
            streak += 1
        }
        let sum = points.reduce(0) { $0 + $1.value }
        return Summary(
            average: sum / points.count,
            best: points.map(\.value).max() ?? 0,
            metCount: points.filter(\.met).count,
            total: points.count,
            streak: streak
        )
    }
}
