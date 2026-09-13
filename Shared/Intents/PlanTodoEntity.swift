import AppIntents
import Foundation
import SwiftData

/// A repeating or irregular todo that can be chosen in a Shortcut. One-off
/// plans are intentionally excluded: this action is for the enduring todo
/// series whose time history should keep accruing in the same place.
struct PlanTodoEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "重复或不定期待办"
    static var defaultQuery = PlanTodoEntityQuery()

    var id: UUID
    var todo: String
    var categoryName: String
    var repeatLabel: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(todo)",
            subtitle: "\(categoryName) · \(repeatLabel)"
        )
    }

    init(plan: PlanEntry) {
        id = plan.id
        todo = plan.todo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (plan.category?.name ?? "未分类待办")
            : plan.todo
        categoryName = plan.category?.name ?? "未分类"
        let type = PlanRepeatType(rawValue: plan.repeatType) ?? .none
        repeatLabel = type.isIrregular ? "不定期" : "重复"
    }
}

struct PlanTodoEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [PlanTodoEntity] {
        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let plans = (try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []
        let usable = plans.filter(Self.isShortcutTodo)
        return identifiers.compactMap { id in
            usable.first(where: { $0.id == id }).map(PlanTodoEntity.init(plan:))
        }
    }

    func suggestedEntities() async throws -> [PlanTodoEntity] {
        let container = ModelContainerFactory.makeShared()
        let context = ModelContext(container)
        let plans = (try? context.fetch(FetchDescriptor<PlanEntry>())) ?? []
        return plans
            .filter(Self.isShortcutTodo)
            .sorted { Self.title(for: $0).localizedStandardCompare(Self.title(for: $1)) == .orderedAscending }
            .map(PlanTodoEntity.init(plan:))
    }

    private static func isShortcutTodo(_ plan: PlanEntry) -> Bool {
        PlanCompletionService.isRecurring(plan) && plan.category != nil
    }

    private static func title(for plan: PlanEntry) -> String {
        let todo = plan.todo.trimmingCharacters(in: .whitespacesAndNewlines)
        return todo.isEmpty ? (plan.category?.name ?? "") : todo
    }
}
