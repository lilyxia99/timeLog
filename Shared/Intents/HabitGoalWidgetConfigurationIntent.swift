import AppIntents
import SwiftData
import WidgetKit

enum HabitGoalWidgetPaging {
    private static let keyPrefix = "habitGoalWidgetMonthOffset."

    static func displayMonth(for goalID: String, now: Date = .now, calendar: Calendar = .current) -> Date {
        let offset = UserDefaults(suiteName: AppGroup.id)?.integer(forKey: keyPrefix + goalID) ?? 0
        let month = calendar.date(byAdding: .month, value: offset, to: now) ?? now
        return calendar.dateInterval(of: .month, for: month)?.start ?? month
    }

    static func shift(goalID: String, by delta: Int) {
        let defaults = UserDefaults(suiteName: AppGroup.id)
        let key = keyPrefix + goalID
        let current = defaults?.integer(forKey: key) ?? 0
        defaults?.set(min(120, max(-120, current + delta)), forKey: key)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.goalWidgetKind)
    }
}

struct PreviousHabitGoalWidgetMonthIntent: AppIntent {
    static var title: LocalizedStringResource = "查看上个月目标"
    /// Reserved for the goal-widget button; don't offer it in Shortcuts search.
    static var isDiscoverable: Bool = false
    static var openAppWhenRun = false
    @Parameter(title: "目标 ID") var goalID: String

    init(goalID: String) { self.goalID = goalID }
    init() { self.goalID = "" }

    func perform() async throws -> some IntentResult {
        HabitGoalWidgetPaging.shift(goalID: goalID, by: -1)
        return .result()
    }
}

struct NextHabitGoalWidgetMonthIntent: AppIntent {
    static var title: LocalizedStringResource = "查看下个月目标"
    /// Reserved for the goal-widget button; don't offer it in Shortcuts search.
    static var isDiscoverable: Bool = false
    static var openAppWhenRun = false
    @Parameter(title: "目标 ID") var goalID: String

    init(goalID: String) { self.goalID = goalID }
    init() { self.goalID = "" }

    func perform() async throws -> some IntentResult {
        HabitGoalWidgetPaging.shift(goalID: goalID, by: 1)
        return .result()
    }
}

enum HabitGoalWidgetRange: String, AppEnum {
    case month
    case threeMonths
    case year

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "中号热力图范围")
    static var caseDisplayRepresentations: [HabitGoalWidgetRange: DisplayRepresentation] = [
        .month: "近一个月",
        .threeMonths: "近三个月",
        .year: "近一年"
    ]
}

enum HabitGoalWidgetDisplayMode: String, AppEnum {
    case heatmap
    case progress
    case progressAndHeatmap
    case trend

    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "显示方式")
    static var caseDisplayRepresentations: [HabitGoalWidgetDisplayMode: DisplayRepresentation] = [
        .heatmap: "热力图",
        .progress: "目标进度",
        .progressAndHeatmap: "进度与热力图",
        .trend: "趋势"
    ]
}

struct HabitGoalEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "小目标")
    static var defaultQuery = HabitGoalEntityQuery()
    let id: UUID
    let title: String
    let subtitle: String
    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: subtitle.isEmpty ? nil : "\(subtitle)")
    }
}

struct HabitGoalEntityQuery: EntityQuery {
    func entities(for identifiers: [HabitGoalEntity.ID]) async throws -> [HabitGoalEntity] {
        let context = ModelContext(ModelContainerFactory.makeShared())
        return identifiers.compactMap { id in
            let descriptor = FetchDescriptor<HabitGoal>(predicate: #Predicate { $0.id == id })
            return (try? context.fetch(descriptor))?.first.map {
                HabitGoalEntity(id: $0.id, title: $0.title, subtitle: $0.subtitle)
            }
        }
    }
    func suggestedEntities() async throws -> [HabitGoalEntity] { loadGoals() }

    private func loadGoals() -> [HabitGoalEntity] {
        let context = ModelContext(ModelContainerFactory.makeShared())
        let goals = (try? context.fetch(FetchDescriptor<HabitGoal>(sortBy: [SortDescriptor(\HabitGoal.createdAt)]))) ?? []
        return goals.filter(\.enabled).map { HabitGoalEntity(id: $0.id, title: $0.title, subtitle: $0.subtitle) }
    }
}

struct HabitGoalWidgetConfigurationIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "目标热力图"
    static var description = IntentDescription("选择要显示的一个小目标。")
    @Parameter(title: "目标") var goal: HabitGoalEntity?
    @Parameter(title: "中号显示范围", default: .threeMonths) var range: HabitGoalWidgetRange
    @Parameter(title: "显示方式", default: .heatmap) var displayMode: HabitGoalWidgetDisplayMode
    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("显示 \(\.$goal)") {
            \.$range
            \.$displayMode
        }
    }
}
