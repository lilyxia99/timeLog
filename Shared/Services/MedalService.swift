import Foundation

/// Works out how far along each medal is, from the same history the goal
/// cards and trend charts read.
enum MedalService {
    /// How much history a medal may look back over. Long enough for a
    /// year-long streak, bounded so the work stays predictable.
    static let historyBuckets = 400

    struct Progress: Equatable {
        let current: Int
        let target: Int
        let comparison: MedalAmountComparison
        let secondaryTarget: Int?
        let secondaryComparison: MedalAmountComparison
        let conditionOperator: MedalConditionOperator

        init(
            current: Int, target: Int, comparison: MedalAmountComparison = .atLeast,
            secondaryTarget: Int? = nil,
            secondaryComparison: MedalAmountComparison = .atLeast,
            conditionOperator: MedalConditionOperator = .and
        ) {
            self.current = current
            self.target = target
            self.comparison = comparison
            self.secondaryTarget = secondaryTarget
            self.secondaryComparison = secondaryComparison
            self.conditionOperator = conditionOperator
        }

        var earned: Bool {
            let primary = meets(current, target: target, comparison: comparison)
            guard let secondaryTarget else { return primary }
            let secondary = meets(current, target: secondaryTarget, comparison: secondaryComparison)
            return conditionOperator == .and ? primary && secondary : primary || secondary
        }
        var fraction: Double {
            guard target > 0 else { return 0 }
            if comparison == .atMost {
                return current == 0 ? 1 : min(1, Double(target) / Double(current))
            }
            return min(1, Double(current) / Double(target))
        }
        var text: String {
            guard let secondaryTarget else { return "\(current)/\(target)" }
            return "\(current)/\(target) \(conditionOperator.title) \(current)/\(secondaryTarget)"
        }

        private func meets(_ value: Int, target: Int, comparison: MedalAmountComparison) -> Bool {
            comparison == .atMost ? value <= target : value >= target
        }
    }

    /// The history every medal on `goal` is scored against. Build it once and
    /// reuse it: it is by far the expensive part.
    static func history(
        for goal: HabitGoal,
        endingAt day: Date = .now,
        entries: [TimeEntry],
        plans: [PlanEntry] = [],
        completions: [PlanCompletion] = [],
        calendar: Calendar = .current
    ) -> [HabitGoalTrend.Point] {
        HabitGoalTrend.series(
            for: goal,
            endingAt: day,
            buckets: historyBuckets,
            entries: entries,
            plans: plans,
            completions: completions,
            calendar: calendar
        )
    }

    static func progress(
        for medal: Medal,
        goal: HabitGoal,
        endingAt day: Date = .now,
        entries: [TimeEntry],
        plans: [PlanEntry] = [],
        completions: [PlanCompletion] = [],
        calendar: Calendar = .current
    ) -> Progress {
        progress(
            for: medal,
            history: history(
                for: goal, endingAt: day, entries: entries,
                plans: plans, completions: completions, calendar: calendar
            ),
            calendar: calendar
        )
    }

    /// Every period in which this medal was earned. Unlike `earnedAt`, which
    /// remains a convenient one-time stamp for older surfaces, this preserves
    /// repeatable awards: a "single day over 60 minutes" medal can be earned
    /// once on every qualifying day.
    static func earnedOccurrences(
        for medal: Medal,
        history points: [HabitGoalTrend.Point],
        calendar: Calendar = .current
    ) -> [Date] {
        let ordered = points.sorted { $0.start < $1.start }
        guard !ordered.isEmpty else { return [] }

        if medal.requirement == .streak {
            var run = 0
            return ordered.compactMap { point in
                run = point.met ? run + 1 : 0
                return run >= medal.amount ? point.start : nil
            }
        }

        guard let component = medal.window.component else {
            return progress(for: medal, history: ordered, calendar: calendar).earned
                ? [ordered.last!.start]
                : []
        }

        var groups: [Date: [HabitGoalTrend.Point]] = [:]
        for point in ordered {
            guard let interval = calendar.dateInterval(of: component, for: point.start) else { continue }
            groups[interval.start, default: []].append(point)
        }
        return groups.compactMap { start, group in
            let value: Int
            switch medal.requirement {
            case .totalMet:
                value = group.filter(\.met).count
            case .totalAmount:
                value = group.reduce(0) { $0 + $1.value }
            case .streak:
                value = 0 // handled above
            }
            let primary = meets(value, target: medal.amount, comparison: medal.amountComparison)
            let earns: Bool
            if medal.hasSecondaryCondition {
                let secondary = meets(value, target: medal.secondaryAmount, comparison: medal.secondaryComparison)
                earns = medal.conditionOperator == .and ? primary && secondary : primary || secondary
            } else {
                earns = primary
            }
            return earns ? start : nil
        }
        .sorted()
    }

    /// Compact, range-scoped title text for widgets. The count is deliberately
    /// calculated from occurrence dates instead of the old single `earnedAt`
    /// property, so repeatable medals accumulate visibly without overflowing
    /// the widget's title row.
    static func widgetMedalSummary(
        medals: [Medal],
        history: [HabitGoalTrend.Point],
        range: DateInterval,
        calendar: Calendar = .current
    ) -> String {
        let counts = medals.reduce(into: [(icon: String, count: Int)]()) { result, medal in
            let count = earnedOccurrences(for: medal, history: history, calendar: calendar)
                .filter { range.contains($0) }
                .count
            guard count > 0 else { return }
            if let index = result.firstIndex(where: { $0.icon == medal.icon }) {
                result[index].count += count
            } else {
                result.append((medal.icon, count))
            }
        }
        return counts.map { $0.count == 1 ? $0.icon : "\($0.icon)×\($0.count)" }
            .joined(separator: " ")
    }

    static func progress(
        for medal: Medal,
        history points: [HabitGoalTrend.Point],
        calendar: Calendar = .current
    ) -> Progress {
        let comparison: MedalAmountComparison = medal.requirement == .totalAmount
            ? medal.amountComparison
            : .atLeast
        let current: Int
        switch medal.requirement {
        case .streak:
            current = HabitGoalTrend.summary(points).streak
        case .totalMet:
            // The best window so far, not the running total: "五天达成" inside
            // one week is a different achievement from five scattered days.
            current = best(points, window: medal.window, calendar: calendar) { group in
                group.filter(\.met).count
            }
        case .totalAmount:
            current = extreme(
                points, window: medal.window, calendar: calendar,
                preferLowest: comparison == .atMost
            ) { group in
                group.reduce(0) { $0 + $1.value }
            }
        }
        let matchedCurrent = medal.hasSecondaryCondition
            ? matchingAmount(
                points, medal: medal, calendar: calendar
            ) ?? current
            : current
        return Progress(
            current: matchedCurrent,
            target: max(1, medal.amount),
            comparison: comparison,
            secondaryTarget: medal.hasSecondaryCondition ? medal.secondaryAmount : nil,
            secondaryComparison: medal.secondaryComparison,
            conditionOperator: medal.conditionOperator
        )
    }

    private static func meets(_ value: Int, target: Int, comparison: MedalAmountComparison) -> Bool {
        comparison == .atMost ? value <= target : value >= target
    }

    /// For a bounded medal (e.g. at least 30 and at most 60), progress must
    /// come from one *same* day/week/month rather than separately taking a
    /// maximum for one half and a minimum for the other.
    private static func matchingAmount(
        _ points: [HabitGoalTrend.Point], medal: Medal, calendar: Calendar
    ) -> Int? {
        guard medal.requirement == .totalAmount, medal.hasSecondaryCondition else { return nil }
        guard let component = medal.window.component else {
            let value = points.reduce(0) { $0 + $1.value }
            let primary = meets(value, target: medal.amount, comparison: medal.amountComparison)
            let secondary = meets(value, target: medal.secondaryAmount, comparison: medal.secondaryComparison)
            return (medal.conditionOperator == .and ? primary && secondary : primary || secondary)
                ? value : nil
        }
        var groups: [Date: [HabitGoalTrend.Point]] = [:]
        for point in points {
            guard let interval = calendar.dateInterval(of: component, for: point.start) else { continue }
            groups[interval.start, default: []].append(point)
        }
        return groups.values
            .map { $0.reduce(0) { $0 + $1.value } }
            .first { value in
                let primary = meets(value, target: medal.amount, comparison: medal.amountComparison)
                let secondary = meets(value, target: medal.secondaryAmount, comparison: medal.secondaryComparison)
                return medal.conditionOperator == .and ? primary && secondary : primary || secondary
            }
    }

    /// Splits `points` by `window` and returns the highest `score` any one
    /// window reached. `allTime` scores the whole history as a single group.
    private static func best(
        _ points: [HabitGoalTrend.Point],
        window: MedalWindow,
        calendar: Calendar,
        score: ([HabitGoalTrend.Point]) -> Int
    ) -> Int {
        guard let component = window.component else { return score(points) }
        var groups: [Date: [HabitGoalTrend.Point]] = [:]
        for point in points {
            guard let interval = calendar.dateInterval(of: component, for: point.start) else { continue }
            groups[interval.start, default: []].append(point)
        }
        return groups.values.map(score).max() ?? 0
    }

    /// At-most duration medals use the lowest concrete period; normal medals
    /// use the highest. The editor excludes all-time for at-most, but this
    /// still gives older/corrupt data a sensible result.
    private static func extreme(
        _ points: [HabitGoalTrend.Point],
        window: MedalWindow,
        calendar: Calendar,
        preferLowest: Bool,
        score: ([HabitGoalTrend.Point]) -> Int
    ) -> Int {
        guard preferLowest else { return best(points, window: window, calendar: calendar, score: score) }
        guard let component = window.component else { return score(points) }
        var groups: [Date: [HabitGoalTrend.Point]] = [:]
        for point in points {
            guard let interval = calendar.dateInterval(of: component, for: point.start) else { continue }
            groups[interval.start, default: []].append(point)
        }
        return groups.values.map(score).min() ?? 0
    }

    /// The medals belonging to `goal`, in display order.
    static func medals(for goal: HabitGoal, in all: [Medal]) -> [Medal] {
        all.filter { $0.goalID == goal.id }
            .sorted {
                $0.sortOrder == $1.sortOrder
                    ? $0.createdAt < $1.createdAt
                    : $0.sortOrder < $1.sortOrder
            }
    }

    /// Stamps `earnedAt` the first time a medal is seen as earned, and clears
    /// it again if the history it was based on went away.
    ///
    /// Returns true when something changed, so the caller knows to save.
    @discardableResult
    static func refreshEarnedStamps(
        medals: [Medal],
        goals: [HabitGoal],
        now: Date = .now,
        entries: [TimeEntry],
        plans: [PlanEntry] = [],
        completions: [PlanCompletion] = [],
        calendar: Calendar = .current
    ) -> Bool {
        var changed = false
        let goalsByID = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var historyByGoal: [UUID: [HabitGoalTrend.Point]] = [:]
        for medal in medals {
            guard let goal = goalsByID[medal.goalID] else { continue }
            let points = historyByGoal[goal.id] ?? {
                let built = history(
                    for: goal, endingAt: now, entries: entries,
                    plans: plans, completions: completions, calendar: calendar
                )
                historyByGoal[goal.id] = built
                return built
            }()
            let earned = progress(for: medal, history: points, calendar: calendar).earned
            if earned, medal.earnedAt == nil {
                medal.earnedAt = now
                changed = true
            } else if !earned, medal.earnedAt != nil {
                medal.earnedAt = nil
                changed = true
            }
        }
        return changed
    }

    /// Most recently earned first — what the widget leads with.
    static func recentlyEarned(_ medals: [Medal]) -> [Medal] {
        medals
            .filter { $0.earnedAt != nil }
            .sorted { ($0.earnedAt ?? .distantPast) > ($1.earnedAt ?? .distantPast) }
    }

    /// The unearned medal closest to completion, so the widget can show
    /// something to aim at once everything visible is already won.
    static func nextUp(
        medals: [Medal],
        goals: [HabitGoal],
        now: Date = .now,
        entries: [TimeEntry],
        plans: [PlanEntry] = [],
        completions: [PlanCompletion] = [],
        calendar: Calendar = .current
    ) -> (medal: Medal, progress: Progress)? {
        let goalsByID = Dictionary(goals.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var historyByGoal: [UUID: [HabitGoalTrend.Point]] = [:]
        return medals
            .compactMap { medal -> (medal: Medal, progress: Progress)? in
                guard let goal = goalsByID[medal.goalID] else { return nil }
                let points = historyByGoal[goal.id] ?? {
                    let built = history(
                        for: goal, endingAt: now, entries: entries,
                        plans: plans, completions: completions, calendar: calendar
                    )
                    historyByGoal[goal.id] = built
                    return built
                }()
                let progress = progress(for: medal, history: points, calendar: calendar)
                return progress.earned ? nil : (medal, progress)
            }
            .max { $0.progress.fraction < $1.progress.fraction }
    }
}
