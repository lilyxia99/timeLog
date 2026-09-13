import Foundation

enum HabitGoalService {
    static func isWithinDateBounds(_ goal: HabitGoal, on day: Date, calendar: Calendar = .current) -> Bool {
        let target = calendar.startOfDay(for: day)
        if let start = goal.startDate, target < calendar.startOfDay(for: start) { return false }
        if let end = goal.endDate, target > calendar.startOfDay(for: end) { return false }
        return true
    }

    static func minutes(for categoryID: UUID, on day: Date, entries: [TimeEntry], calendar: Calendar = .current) -> Int {
        Int((DayStats.totals(for: day, entries: entries)[categoryID] ?? 0) / 60_000)
    }

    static func minutes(
        for goal: HabitGoal,
        on day: Date,
        entries: [TimeEntry],
        calendar: Calendar = .current,
        now: Date = .now
    ) -> Int {
        guard let range = calendar.dateInterval(of: .day, for: day) else { return 0 }
        return minutes(for: goal, during: range, entries: entries, calendar: calendar, now: now)
    }

    static func minutes(
        for goal: HabitGoal,
        during range: DateInterval,
        entries: [TimeEntry],
        calendar: Calendar = .current,
        now: Date = .now
    ) -> Int {
        return entries.reduce(0) { total, entry in
            guard matches(entry, goal: goal), entry.startTs < range.end, (entry.endTs ?? now) > range.start,
                  isWithinDateBounds(goal, on: entry.startTs, calendar: calendar)
            else { return total }
            let clippedStart = max(entry.startTs, range.start)
            let clippedEnd = min(entry.endTs ?? now, range.end)
            return total + Int(max(0, clippedEnd.timeIntervalSince(clippedStart)) / 60)
        }
    }

    static func matches(_ entry: TimeEntry, goal: HabitGoal) -> Bool {
        let categoryMatch = goal.counts(.category)
            && (entry.category.map { goal.countedCategoryIDs.contains($0.id) } ?? false)
        let todoMatch = (goal.counts(.recurringTodo) || goal.counts(.irregularTodo))
            && (entry.linkedPlanID.map { goal.countedPlanIDs.contains($0) } ?? false)
        return categoryMatch || todoMatch
    }

    static func monthlyMinutes(
        for goal: HabitGoal,
        monthContaining day: Date,
        entries: [TimeEntry],
        calendar: Calendar = .current,
        now: Date = .now
    ) -> Int {
        guard let range = calendar.dateInterval(of: .month, for: day) else { return 0 }
        return minutes(for: goal, during: range, entries: entries, calendar: calendar, now: now)
    }

    static func weeklyMinutes(
        for goal: HabitGoal,
        weekContaining day: Date,
        entries: [TimeEntry],
        calendar: Calendar = .current,
        now: Date = .now
    ) -> Int {
        guard let range = calendar.dateInterval(of: .weekOfYear, for: day) else { return 0 }
        return minutes(for: goal, during: range, entries: entries, calendar: calendar, now: now)
    }

    /// Counts completed plan occurrences in the selected month. One-off plans
    /// have no PlanCompletion row, so their own completed state is included
    /// using their scheduled date; recurring plans contribute their individual
    /// completion records instead.
    static func completionCount(
        for goal: HabitGoal,
        during range: DateInterval,
        plans: [PlanEntry],
        completions: [PlanCompletion],
        calendar: Calendar = .current
    ) -> Int {
        // Each selected source contributes its own plans; a plan reachable
        // through two sources is still only counted once.
        var seenPlanIDs = Set<UUID>()
        let eligiblePlans = plans.filter { plan in
            let viaCategory = goal.counts(.category)
                && (plan.category.map { goal.countedCategoryIDs.contains($0.id) } ?? false)
            let viaRecurring = goal.counts(.recurringTodo)
                && goal.countedPlanIDs.contains(plan.id)
                && PlanCompletionService.isRecurring(plan)
                && !IrregularPlanService.isIrregular(plan)
            let viaIrregular = goal.counts(.irregularTodo)
                && goal.countedPlanIDs.contains(plan.id)
                && IrregularPlanService.isIrregular(plan)
            guard viaCategory || viaRecurring || viaIrregular else { return false }
            return seenPlanIDs.insert(plan.id).inserted
        }
        let eligiblePlanIDs = Set(eligiblePlans.map(\.id))
        let recurringIDs = Set(eligiblePlans.filter(PlanCompletionService.isRecurring).map(\.id))
        let recurringCount = completions.filter {
            recurringIDs.contains($0.planID)
                && $0.date >= range.start && $0.date < range.end
                && isWithinDateBounds(goal, on: $0.date, calendar: calendar)
        }.count
        let oneOffCount = eligiblePlans.filter {
            eligiblePlanIDs.contains($0.id)
                && !PlanCompletionService.isRecurring($0)
                && $0.done
                && $0.date >= range.start && $0.date < range.end
                && isWithinDateBounds(goal, on: $0.date, calendar: calendar)
        }.count
        return recurringCount + oneOffCount
    }

    static func completionCount(
        for goal: HabitGoal,
        containing day: Date,
        plans: [PlanEntry],
        completions: [PlanCompletion],
        calendar: Calendar = .current
    ) -> Int {
        let component: Calendar.Component
        switch goal.completionPeriod {
        case .day: component = .day
        case .week: component = .weekOfYear
        case .month: component = .month
        }
        let everyN = max(1, goal.completionEveryN)
        if everyN == 1, let range = calendar.dateInterval(of: component, for: day) {
            return completionCount(for: goal, during: range, plans: plans, completions: completions, calendar: calendar)
        }
        let anchor = calendar.startOfDay(for: goal.startDate ?? goal.createdAt)
        let target = calendar.startOfDay(for: day)
        guard target >= anchor else { return 0 }
        let distance: Int
        switch goal.completionPeriod {
        case .day:
            distance = calendar.dateComponents([.day], from: anchor, to: target).day ?? 0
        case .week:
            distance = (calendar.dateComponents([.day], from: anchor, to: target).day ?? 0) / 7
        case .month:
            distance = calendar.dateComponents([.month], from: anchor, to: target).month ?? 0
        }
        let step = max(0, distance / everyN) * everyN
        guard let start = calendar.date(byAdding: component, value: step, to: anchor),
              let end = calendar.date(byAdding: component, value: everyN, to: start)
        else { return 0 }
        let range = DateInterval(start: start, end: end)
        return completionCount(for: goal, during: range, plans: plans, completions: completions, calendar: calendar)
    }

    static func monthlyCompletionCount(
        for goal: HabitGoal,
        monthContaining day: Date,
        plans: [PlanEntry],
        completions: [PlanCompletion],
        calendar: Calendar = .current
    ) -> Int {
        guard let range = calendar.dateInterval(of: .month, for: day) else { return 0 }
        return completionCount(for: goal, during: range, plans: plans, completions: completions, calendar: calendar)
    }

    static func completedTodoCount(
        for goal: HabitGoal,
        on day: Date,
        plans: [PlanEntry],
        completions: [PlanCompletion],
        calendar: Calendar = .current
    ) -> Int {
        guard isWithinDateBounds(goal, on: day, calendar: calendar) else { return 0 }
        let dayStart = calendar.startOfDay(for: day)
        let matchingPlans = plans.filter { plan in
            plan.category.map { goal.countedCategoryIDs.contains($0.id) } ?? false
        }
        let recurringIDs = Set(matchingPlans.filter(PlanCompletionService.isRecurring).map(\.id))
        let recurring = completions.filter {
            recurringIDs.contains($0.planID) && calendar.isDate($0.date, inSameDayAs: dayStart)
        }.count
        let oneOff = matchingPlans.filter {
            !PlanCompletionService.isRecurring($0) && $0.done && calendar.isDate($0.date, inSameDayAs: dayStart)
        }.count
        return recurring + oneOff
    }

    static func isActiveDay(_ goal: HabitGoal, on day: Date, calendar: Calendar = .current) -> Bool {
        guard isWithinDateBounds(goal, on: day, calendar: calendar) else { return false }
        guard goal.kind == .weeklyDayMinimum else { return true }
        let weekday = PlanRecurrence.mondayWeekday(day, calendar: calendar)
        return goal.weekdayMask & (1 << (weekday - 1)) != 0
    }

    static func isMet(
        _ goal: HabitGoal,
        on day: Date,
        entries: [TimeEntry],
        plans: [PlanEntry] = [],
        completions: [PlanCompletion] = [],
        calendar: Calendar = .current
    ) -> Bool {
        guard isActiveDay(goal, on: day, calendar: calendar) else { return false }
        let minutes = minutes(for: goal, on: day, entries: entries, calendar: calendar)
        switch goal.kind {
        case .dailyMinimum, .weeklyDayMinimum: return minutes >= goal.targetMinutes
        case .dailyMaximum: return minutes <= goal.targetMinutes
        case .weeklyTotal: return weeklyMinutes(for: goal, weekContaining: day, entries: entries, calendar: calendar) >= goal.targetMinutes
        case .monthlyTotal: return monthlyMinutes(for: goal, monthContaining: day, entries: entries, calendar: calendar) >= goal.targetMinutes
        case .monthlyCompletionCount:
            return completionCount(for: goal, containing: day, plans: plans, completions: completions, calendar: calendar) >= goal.targetMinutes
        }
    }

    static func averageDailyMinutes(for goal: HabitGoal, endingAt day: Date = .now, entries: [TimeEntry], days: Int = 30, calendar: Calendar = .current) -> Int {
        let end = calendar.startOfDay(for: day)
        let values = (0..<max(1, days)).compactMap { offset in calendar.date(byAdding: .day, value: -offset, to: end) }
            .filter { isActiveDay(goal, on: $0, calendar: calendar) }
            .map { minutes(for: goal, on: $0, entries: entries, calendar: calendar) }
        return values.reduce(0, +) / max(1, values.count)
    }
}
