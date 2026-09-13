import AppIntents
import Foundation
import SwiftData

/// Quickly adds a plain TimeLog memo/todo. The optional note is appended on a
/// new line because plain todos intentionally use one editable text body.
struct AddPlainTodoIntent: AppIntent {
    static var title: LocalizedStringResource = "快速添加普通待办"
    static var description = IntentDescription("添加一个普通待办，可选填写备注和日期。")
    static var openAppWhenRun = false

    @Parameter(title: "待办") var title: String
    @Parameter(title: "备注") var note: String?
    @Parameter(title: "日期") var date: Date?

    /// Tests inject an in-memory store; Shortcuts uses the shared app store.
    var testContainer: ModelContainer?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let context = ModelContext(testContainer ?? ModelContainerFactory.makeShared())
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return .result(dialog: "待办内容不能为空。") }
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let body = cleanNote.isEmpty ? cleanTitle : "\(cleanTitle)\n\(cleanNote)"
        let targetDay = Calendar.current.startOfDay(for: date ?? .now)
        context.insert(Memo(date: targetDay, text: body))
        try context.save()
        AppGroup.markDataChanged()
        WidgetRefresher.refreshWidgetsOnly(context: context)
        return .result(dialog: "已添加普通待办：\(cleanTitle)")
    }
}

struct NotionSubscriptionEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Notion 订阅日历"
    static var defaultQuery = NotionSubscriptionEntityQuery()

    let id: UUID
    let name: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }
}

struct NotionSubscriptionEntityQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [NotionSubscriptionEntity] {
        let context = ModelContext(ModelContainerFactory.makeShared())
        let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
        return subscriptions
            .filter { identifiers.contains($0.id) && Self.isUsable($0) }
            .map { NotionSubscriptionEntity(id: $0.id, name: $0.title) }
    }

    func suggestedEntities() async throws -> [NotionSubscriptionEntity] {
        let context = ModelContext(ModelContainerFactory.makeShared())
        return ((try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? [])
            .filter(Self.isUsable)
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map { NotionSubscriptionEntity(id: $0.id, name: $0.title) }
    }

    private static func isUsable(_ subscription: CalendarSubscription) -> Bool {
        subscription.enabled
            && subscription.source == NotionCalendarService.source
            && subscription.notionDataSourceID != nil
            && subscription.notionTitlePropertyID != nil
            && subscription.notionDatePropertyID != nil
    }
}

/// A writable property read live from each connected Notion database. Its
/// display name includes the database so a Shortcut never silently writes a
/// same-named property belonging to a different subscription.
struct NotionPropertyEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Notion Property"
    static var defaultQuery = NotionPropertyEntityQuery()

    let id: String
    let subscriptionID: UUID
    let propertyID: String
    let databaseName: String
    let propertyName: String
    let kind: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(propertyName)", subtitle: "\(databaseName) · \(kind)")
    }
}

struct NotionPropertyEntityQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [NotionPropertyEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }

    func suggestedEntities() async throws -> [NotionPropertyEntity] {
        let context = ModelContext(ModelContainerFactory.makeShared())
        let subscriptions = ((try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? [])
            .filter { $0.enabled && $0.source == NotionCalendarService.source }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return await entities(for: subscriptions)
    }

    func suggestedEntities(for subscriptionID: UUID) async throws -> [NotionPropertyEntity] {
        let context = ModelContext(ModelContainerFactory.makeShared())
        let subscriptions = ((try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? [])
            .filter {
                $0.id == subscriptionID
                    && $0.enabled
                    && $0.source == NotionCalendarService.source
            }
        return await entities(for: subscriptions)
    }

    private func entities(for subscriptions: [CalendarSubscription]) async -> [NotionPropertyEntity] {
        var result: [NotionPropertyEntity] = []
        for subscription in subscriptions {
            guard let schema = try? await NotionCalendarService.inspect(subscription) else { continue }
            result += schema.properties
                .filter { !["title", "created_time", "last_edited_time", "formula", "rollup", "people", "relation", "files"].contains($0.kind) }
                .map { property in
                    NotionPropertyEntity(
                        id: "\(subscription.id.uuidString)::\(property.id)",
                        subscriptionID: subscription.id,
                        propertyID: property.id,
                        databaseName: subscription.title,
                        propertyName: property.name,
                        kind: property.kindLabel
                    )
                }
        }
        return result
    }
}

/// Keeps each property picker scoped to the database already selected in the
/// Shortcut. Before a database is chosen it still offers every writable
/// property, which lets Shortcuts present a useful prompt in either order.
struct NotionPropertyOptionsProvider: DynamicOptionsProvider {
    @IntentParameterDependency<AddNotionTaskIntent>(\.$database) private var intent

    func results() async throws -> [NotionPropertyEntity] {
        guard let database = intent?.database else {
            return try await NotionPropertyEntityQuery().suggestedEntities()
        }
        return try await NotionPropertyEntityQuery().suggestedEntities(for: database.id)
    }
}

/// Creates a Notion database page without exposing the saved integration token.
/// Three optional property/value pairs cover common Shortcut workflows while
/// keeping every property's picker populated from the live Notion schema.
struct AddNotionTaskIntent: AppIntent {
    static var title: LocalizedStringResource = "添加 Notion 数据库任务"
    static var description = IntentDescription("选择已连接的 Notion 数据库，添加任务并可填写额外 property。")
    static var openAppWhenRun = false

    @Parameter(title: "Notion 数据库") var database: NotionSubscriptionEntity
    @Parameter(title: "标题") var title: String
    @Parameter(title: "日期") var date: Date?
    @Parameter(title: "全天", default: true) var allDay: Bool
    @Parameter(title: "Property 1", optionsProvider: NotionPropertyOptionsProvider()) var property1: NotionPropertyEntity?
    @Parameter(title: "Property 1 的值") var value1: String?
    @Parameter(title: "Property 2", optionsProvider: NotionPropertyOptionsProvider()) var property2: NotionPropertyEntity?
    @Parameter(title: "Property 2 的值") var value2: String?
    @Parameter(title: "Property 3", optionsProvider: NotionPropertyOptionsProvider()) var property3: NotionPropertyEntity?
    @Parameter(title: "Property 3 的值") var value3: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return .result(dialog: "Notion 任务标题不能为空。") }
        let pairs = [(property1, value1), (property2, value2), (property3, value3)]
        var values: [NotionCalendarService.ShortcutPropertyValue] = []
        for (property, rawValue) in pairs {
            guard let property, property.subscriptionID == database.id,
                  let rawValue, !rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { continue }
            values.append(.init(propertyID: property.propertyID, value: rawValue))
        }
        let context = ModelContext(ModelContainerFactory.makeShared())
        do {
            try await NotionCalendarService.createTask(
                subscriptionID: database.id,
                title: cleanTitle,
                date: date ?? .now,
                allDay: allDay,
                propertyValues: values,
                in: context
            )
            AppGroup.markDataChanged()
            WidgetRefresher.refreshWidgetsOnly(context: context)
            return .result(dialog: "已添加到 \(database.name)：\(cleanTitle)")
        } catch {
            return .result(dialog: "添加失败：\(error.localizedDescription)")
        }
    }
}
