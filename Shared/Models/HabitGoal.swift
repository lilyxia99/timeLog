import Foundation
import SwiftData

enum HabitGoalKind: String, CaseIterable, Identifiable {
    case dailyMinimum, dailyMaximum, weeklyTotal, monthlyTotal, monthlyCompletionCount, weeklyDayMinimum

    var id: String { rawValue }
    var title: String {
        switch self {
        case .dailyMinimum: return "每天至少"
        case .dailyMaximum: return "每天不超过"
        case .weeklyTotal: return "本周累计"
        case .monthlyTotal: return "本月累计"
        case .monthlyCompletionCount: return "完成待办次数"
        case .weeklyDayMinimum: return "每周指定日"
        }
    }
}

enum HabitGoalCompletionSource: String, CaseIterable, Identifiable {
    case category, recurringTodo, irregularTodo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .category: return "分类待办"
        case .recurringTodo: return "重复待办"
        case .irregularTodo: return "不定期待办"
        }
    }
}

enum HabitGoalCompletionPeriod: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String { rawValue }
    var title: String { switch self { case .day: return "每日"; case .week: return "每周"; case .month: return "每月" } }
}

/// A locally calculated target based on one category's recorded time.
@Model
final class HabitGoal {
    @Attribute(.unique) var id: UUID
    var title: String
    var subtitle: String
    var categoryID: UUID
    var kindRaw: String
    var targetMinutes: Int
    /// Monday = bit 0 … Sunday = bit 6. Used by weekly-day goals.
    var weekdayMask: Int
    /// These fields apply only to `.monthlyCompletionCount`; the older name is
    /// kept so existing stored goals remain valid after the feature expands to
    /// daily and weekly targets.
    var completionSourceRaw: String = HabitGoalCompletionSource.category.rawValue
    /// Every source this goal counts, comma-joined. Empty means "whatever
    /// `completionSourceRaw` says", which is how goals saved before sources
    /// became multi-select keep working without a migration.
    var completionSourcesRaw: String = ""
    var completionPlanID: UUID?
    /// Further todos this goal also counts, comma-joined like
    /// `additionalCategoryIDsRaw`. `completionPlanID` stays the primary one.
    var additionalPlanIDsRaw: String = ""
    var completionPeriodRaw: String = HabitGoalCompletionPeriod.month.rawValue
    var completionEveryN: Int = 1
    /// Extra categories this goal also counts, stored as comma-joined UUID
    /// strings so the stored shape stays a plain String across migrations.
    /// `categoryID` remains the primary one — it decides the goal's colour and
    /// label — and is never repeated here.
    var additionalCategoryIDsRaw: String = ""
    /// Nil means use the selected category's colour.
    var customColorHex: String?
    var startDate: Date?
    var endDate: Date?
    /// Goal warnings are opt-in. Minimum goals fire at a clock time; maximum
    /// goals fire when recorded time reaches `targetMinutes - warningLeadMinutes`.
    var warningEnabled: Bool = false
    var warningMinuteOfDay: Int = 20 * 60
    var warningLeadMinutes: Int = 10
    var createdAt: Date
    var enabled: Bool

    init(
        id: UUID = UUID(), title: String, subtitle: String = "", categoryID: UUID,
        kind: HabitGoalKind, targetMinutes: Int, weekdayMask: Int = 0b111_1111,
        createdAt: Date = .now, enabled: Bool = true,
        startDate: Date? = nil, endDate: Date? = nil,
        completionSource: HabitGoalCompletionSource = .category,
        completionSources: [HabitGoalCompletionSource] = [],
        completionPlanID: UUID? = nil,
        completionPeriod: HabitGoalCompletionPeriod = .month,
        completionEveryN: Int = 1,
        additionalCategoryIDs: [UUID] = [],
        additionalPlanIDs: [UUID] = [],
        customColorHex: String? = nil,
        warningEnabled: Bool = false,
        warningMinuteOfDay: Int = 20 * 60,
        warningLeadMinutes: Int = 10
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.categoryID = categoryID
        self.kindRaw = kind.rawValue
        self.targetMinutes = max(1, targetMinutes)
        self.weekdayMask = weekdayMask
        self.completionSourceRaw = completionSource.rawValue
        var seenSources = Set<String>()
        self.completionSourcesRaw = completionSources
            .map(\.rawValue)
            .filter { seenSources.insert($0).inserted }
            .joined(separator: ",")
        self.completionPlanID = completionPlanID
        self.completionPeriodRaw = completionPeriod.rawValue
        self.completionEveryN = max(1, completionEveryN)
        var seenPlans = Set<UUID>()
        self.additionalPlanIDsRaw = additionalPlanIDs
            .filter { $0 != completionPlanID && seenPlans.insert($0).inserted }
            .map(\.uuidString)
            .joined(separator: ",")
        var seenCategories = Set<UUID>()
        self.additionalCategoryIDsRaw = additionalCategoryIDs
            .filter { $0 != categoryID && seenCategories.insert($0).inserted }
            .map(\.uuidString)
            .joined(separator: ",")
        self.customColorHex = customColorHex
        self.startDate = startDate.map { Calendar.current.startOfDay(for: $0) }
        self.endDate = endDate.map { Calendar.current.startOfDay(for: $0) }
        self.warningEnabled = warningEnabled
        self.warningMinuteOfDay = min(23 * 60 + 59, max(0, warningMinuteOfDay))
        self.warningLeadMinutes = max(1, warningLeadMinutes)
        self.createdAt = createdAt
        self.enabled = enabled
    }

    var kind: HabitGoalKind {
        get { HabitGoalKind(rawValue: kindRaw) ?? .dailyMinimum }
        set { kindRaw = newValue.rawValue }
    }

    var completionSource: HabitGoalCompletionSource {
        get { HabitGoalCompletionSource(rawValue: completionSourceRaw) ?? .category }
        set { completionSourceRaw = newValue.rawValue }
    }

    /// The sources actually counted. Falls back to the single legacy source
    /// so an older goal reads as a one-element set rather than an empty one.
    var completionSources: [HabitGoalCompletionSource] {
        get {
            let parsed = completionSourcesRaw
                .split(separator: ",")
                .compactMap { HabitGoalCompletionSource(rawValue: String($0)) }
            return parsed.isEmpty ? [completionSource] : parsed
        }
        set {
            var seen = Set<String>()
            let unique = newValue.filter { seen.insert($0.rawValue).inserted }
            completionSourcesRaw = unique.map(\.rawValue).joined(separator: ",")
            // Keep the legacy field pointing at the first source so anything
            // still reading it stays correct.
            if let first = unique.first { completionSourceRaw = first.rawValue }
        }
    }

    func counts(_ source: HabitGoalCompletionSource) -> Bool {
        completionSources.contains(source)
    }

    var completionPeriod: HabitGoalCompletionPeriod {
        get { HabitGoalCompletionPeriod(rawValue: completionPeriodRaw) ?? .month }
        set { completionPeriodRaw = newValue.rawValue }
    }

    /// Extra categories beyond the primary one.
    var additionalCategoryIDs: [UUID] {
        get {
            additionalCategoryIDsRaw
                .split(separator: ",")
                .compactMap { UUID(uuidString: String($0)) }
        }
        set {
            // The primary category is implicit, so storing it again would
            // double-count nothing but does make the editor confusing.
            let unique = newValue.filter { $0 != categoryID }
            var seen = Set<UUID>()
            additionalCategoryIDsRaw = unique
                .filter { seen.insert($0).inserted }
                .map(\.uuidString)
                .joined(separator: ",")
        }
    }

    /// Every category this goal counts, primary first.
    var countedCategoryIDs: [UUID] { [categoryID] + additionalCategoryIDs }

    /// Further todos beyond the primary one.
    var additionalPlanIDs: [UUID] {
        get {
            additionalPlanIDsRaw
                .split(separator: ",")
                .compactMap { UUID(uuidString: String($0)) }
        }
        set {
            let primary = completionPlanID
            var seen = Set<UUID>()
            additionalPlanIDsRaw = newValue
                .filter { $0 != primary && seen.insert($0).inserted }
                .map(\.uuidString)
                .joined(separator: ",")
        }
    }

    /// Every todo this goal counts, primary first. Empty when the goal is
    /// measured by category rather than by todo.
    var countedPlanIDs: [UUID] {
        guard let completionPlanID else { return additionalPlanIDs }
        return [completionPlanID] + additionalPlanIDs
    }
}

// MARK: - Backup

extension BackupPayload.HabitGoalDTO {
    init(goal: HabitGoal) {
        self.init(
            id: goal.id,
            title: goal.title,
            subtitle: goal.subtitle,
            categoryId: goal.categoryID,
            kindRaw: goal.kindRaw,
            targetMinutes: goal.targetMinutes,
            weekdayMask: goal.weekdayMask,
            completionSourceRaw: goal.completionSourceRaw,
            completionSourcesRaw: goal.completionSourcesRaw,
            completionPlanId: goal.completionPlanID,
            additionalPlanIDsRaw: goal.additionalPlanIDsRaw,
            completionPeriodRaw: goal.completionPeriodRaw,
            completionEveryN: goal.completionEveryN,
            additionalCategoryIDsRaw: goal.additionalCategoryIDsRaw,
            customColorHex: goal.customColorHex,
            startDate: goal.startDate,
            endDate: goal.endDate,
            warningEnabled: goal.warningEnabled,
            warningMinuteOfDay: goal.warningMinuteOfDay,
            warningLeadMinutes: goal.warningLeadMinutes,
            createdAt: goal.createdAt,
            enabled: goal.enabled
        )
    }
}

extension HabitGoal {
    /// Rebuilds a goal from a backup. The raw string fields are assigned
    /// straight across rather than through the normalising initialiser, so a
    /// restore reproduces exactly what was backed up.
    convenience init(dto: BackupPayload.HabitGoalDTO) {
        self.init(
            id: dto.id,
            title: dto.title,
            subtitle: dto.subtitle,
            categoryID: dto.categoryId,
            kind: HabitGoalKind(rawValue: dto.kindRaw) ?? .dailyMinimum,
            targetMinutes: dto.targetMinutes,
            weekdayMask: dto.weekdayMask,
            createdAt: dto.createdAt,
            enabled: dto.enabled,
            completionPlanID: dto.completionPlanId,
            completionEveryN: dto.completionEveryN,
            customColorHex: dto.customColorHex,
            warningEnabled: dto.warningEnabled,
            warningMinuteOfDay: dto.warningMinuteOfDay,
            warningLeadMinutes: dto.warningLeadMinutes
        )
        kindRaw = dto.kindRaw
        completionSourceRaw = dto.completionSourceRaw
        completionSourcesRaw = dto.completionSourcesRaw
        additionalPlanIDsRaw = dto.additionalPlanIDsRaw
        completionPeriodRaw = dto.completionPeriodRaw
        additionalCategoryIDsRaw = dto.additionalCategoryIDsRaw
        // The initialiser snaps these to the start of the day; the backup
        // already holds the stored value, so keep it as-is.
        startDate = dto.startDate
        endDate = dto.endDate
    }
}
