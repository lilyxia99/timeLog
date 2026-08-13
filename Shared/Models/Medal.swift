import Foundation
import SwiftData

/// What a medal asks of you.
enum MedalRequirement: String, CaseIterable, Identifiable, Codable {
    /// N periods met in an unbroken run, counting back from the newest.
    case streak
    /// N periods met in total, whether or not they were consecutive.
    case totalMet
    /// N minutes (or completions, for a count goal) accumulated in total.
    case totalAmount

    var id: String { rawValue }

    var title: String {
        switch self {
        case .streak: return "连续达成"
        case .totalMet: return "累计达成"
        case .totalAmount: return "累计数量"
        }
    }

    /// Unit shown after the number, given whether the goal counts completions.
    func unit(countsCompletions: Bool) -> String {
        switch self {
        case .streak, .totalMet: return "次"
        case .totalAmount: return countsCompletions ? "次" : "分"
        }
    }
}

/// The stretch of time a medal's count is measured over.
///
/// `allTime` sums the whole history; the others ask "was there ever a single
/// day / week / month that reached this?", which is what makes "目标是一天 30
/// 分钟，但某天做到 60 分钟" worth a medal of its own.
enum MedalWindow: String, CaseIterable, Identifiable, Codable {
    case allTime, day, week, month

    var id: String { rawValue }

    var title: String {
        switch self {
        case .allTime: return "全部时间"
        case .day: return "某一天内"
        case .week: return "某一周内"
        case .month: return "某一个月内"
        }
    }

    /// Short form for a progress label, e.g. "单日最高".
    var shortTitle: String {
        switch self {
        case .allTime: return "累计"
        case .day: return "单日"
        case .week: return "单周"
        case .month: return "单月"
        }
    }

    var component: Calendar.Component? {
        switch self {
        case .allTime: return nil
        case .day: return .day
        case .week: return .weekOfYear
        case .month: return .month
        }
    }
}

/// A user-defined award attached to one goal.
///
/// Progress is always recomputed from the recorded history rather than being
/// incremented as things happen, so editing or deleting past time keeps the
/// medals honest. `earnedAt` is only a stamp of when it was *first* seen as
/// earned, so the widget can say "刚刚拿到".
@Model
final class Medal {
    @Attribute(.unique) var id: UUID
    var goalID: UUID
    var title: String
    /// One or two characters — an emoji reads better than an SF Symbol here.
    var icon: String
    var requirementRaw: String
    /// Empty means `allTime`, so medals defined before windows existed keep
    /// counting the way they did.
    var windowRaw: String = ""
    var amount: Int
    var earnedAt: Date?
    var createdAt: Date
    var sortOrder: Int

    init(
        id: UUID = UUID(),
        goalID: UUID,
        title: String,
        icon: String = "🏅",
        requirement: MedalRequirement = .streak,
        window: MedalWindow = .allTime,
        amount: Int = 7,
        earnedAt: Date? = nil,
        createdAt: Date = .now,
        sortOrder: Int = 0
    ) {
        self.id = id
        self.goalID = goalID
        self.title = title
        self.icon = icon
        self.requirementRaw = requirement.rawValue
        self.windowRaw = window == .allTime ? "" : window.rawValue
        self.amount = max(1, amount)
        self.earnedAt = earnedAt
        self.createdAt = createdAt
        self.sortOrder = sortOrder
    }

    var requirement: MedalRequirement {
        get { MedalRequirement(rawValue: requirementRaw) ?? .streak }
        set { requirementRaw = newValue.rawValue }
    }

    /// A streak is inherently consecutive, so a window would mean nothing for
    /// it — it always reads as `allTime`.
    var window: MedalWindow {
        get {
            guard requirement != .streak else { return .allTime }
            return MedalWindow(rawValue: windowRaw) ?? .allTime
        }
        set { windowRaw = newValue == .allTime ? "" : newValue.rawValue }
    }
}

/// Which requirement / window combinations are worth offering.
///
/// A window smaller than the goal's own period measures nothing: a weekly goal
/// has one value per week, so asking about "某一天内" just re-reads that week.
/// And counting *periods met* only says something when the window holds more
/// than one of them — "单日达成天数" can only ever be 0 or 1, which is what
/// made that combination nonsense.
enum MedalOptions {
    private static func rank(_ unit: HabitGoalTrend.Granularity) -> Int {
        switch unit {
        case .day: return 0
        case .week: return 1
        case .month: return 2
        }
    }

    private static func rank(_ window: MedalWindow) -> Int? {
        switch window {
        case .allTime: return nil
        case .day: return 0
        case .week: return 1
        case .month: return 2
        }
    }

    /// Windows that make sense for `goal` under `requirement`.
    static func windows(
        for goal: HabitGoal,
        requirement: MedalRequirement
    ) -> [MedalWindow] {
        guard requirement != .streak else { return [.allTime] }
        let goalRank = rank(HabitGoalTrend.granularity(for: goal))
        return MedalWindow.allCases.filter { window in
            guard let windowRank = rank(window) else { return true }
            // Counting met periods needs room for more than one of them.
            return requirement == .totalMet ? windowRank > goalRank : windowRank >= goalRank
        }
    }

    /// Requirements that make sense for `goal` in `window`.
    static func requirements(for goal: HabitGoal, window: MedalWindow) -> [MedalRequirement] {
        MedalRequirement.allCases.filter { requirement in
            windows(for: goal, requirement: requirement).contains(window)
        }
    }

    /// The window to fall back to when the current one stops being valid.
    static func resolvedWindow(
        _ window: MedalWindow,
        for goal: HabitGoal,
        requirement: MedalRequirement
    ) -> MedalWindow {
        let allowed = windows(for: goal, requirement: requirement)
        if allowed.contains(window) { return window }
        // Prefer the smallest still-meaningful window over "all time", which
        // is a different kind of achievement.
        return allowed.first { $0 != .allTime } ?? .allTime
    }
}
