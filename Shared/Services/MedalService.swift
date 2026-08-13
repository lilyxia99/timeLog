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

        var earned: Bool { current >= target }
        var fraction: Double {
            guard target > 0 else { return 0 }
            return min(1, Double(current) / Double(target))
        }
        var text: String { "\(min(current, target))/\(target)" }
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

    static func progress(
        for medal: Medal,
        history points: [HabitGoalTrend.Point],
        calendar: Calendar = .current
    ) -> Progress {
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
            current = best(points, window: medal.window, calendar: calendar) { group in
                group.reduce(0) { $0 + $1.value }
            }
        }
        return Progress(current: current, target: max(1, medal.amount))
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
