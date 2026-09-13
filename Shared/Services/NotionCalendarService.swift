import Foundation
import Security
import SwiftData

/// A small, native Notion REST client for database-backed calendar todos.
/// Tokens never enter SwiftData or the app-group store: each subscription's
/// token is kept in the device Keychain instead.
enum NotionCalendarService {
    static let source = "notion"
    private static let api = URL(string: "https://api.notion.com/v1")!
    private static let version = "2026-03-11"
    private static let keychainService = "com.homarr.timelog.notion-calendar"

    struct Property: Identifiable, Hashable {
        let id: String
        let name: String
        let kind: String
        let options: [StatusOption]

        var displayName: String { "\(name)（\(kindLabel)）" }
        var kindLabel: String {
            switch kind {
            case "title": return "标题"
            case "date": return "日期"
            case "checkbox": return "勾选"
            case "status": return "状态"
            case "select": return "单选"
            case "multi_select": return "多选"
            case "number": return "数字"
            default: return kind
            }
        }
    }

    struct StatusOption: Identifiable, Hashable {
        let id: String
        let name: String
    }

    struct Schema: Hashable {
        let title: String
        let dataSourceID: String
        let properties: [Property]
    }

    enum ServiceError: LocalizedError {
        case invalidDatabaseLink
        case noDataSource
        case invalidResponse
        case http(Int, String)
        case missingConfiguration
        case unsupportedProperty(String)

        var errorDescription: String? {
            switch self {
            case .invalidDatabaseLink: return "请粘贴 Notion 数据库链接或数据库 ID"
            case .noDataSource: return "这个数据库没有可读取的数据源"
            case .invalidResponse: return "Notion 返回的数据无法读取"
            case .http(let code, let message): return "Notion 返回 \(code)：\(message)"
            case .missingConfiguration: return "请先选择标题和日期 property"
            case .unsupportedProperty(let name): return "暂时不能从快捷指令写入 Notion property：\(name)"
            }
        }
    }

    struct ShortcutPropertyValue: Sendable {
        let propertyID: String
        let value: String
    }

    // MARK: Connection + schema

    /// Reads a database URL, resolves its first data source, and returns its
    /// property schema for the Settings dropdowns.
    static func inspect(databaseInput: String, token: String) async throws -> Schema {
        guard let databaseID = databaseID(from: databaseInput) else { throw ServiceError.invalidDatabaseLink }
        let database = try await request(path: "databases/\(databaseID)", token: token)
        guard let sources = database["data_sources"] as? [[String: Any]],
              let first = sources.first,
              let sourceID = first["id"] as? String
        else { throw ServiceError.noDataSource }
        let source = try await request(path: "data_sources/\(sourceID)", token: token)
        guard let rawProperties = source["properties"] as? [String: Any] else { throw ServiceError.invalidResponse }
        let properties = rawProperties.compactMap { name, raw -> Property? in
            guard let value = raw as? [String: Any],
                  let id = value["id"] as? String,
                  let kind = value["type"] as? String
            else { return nil }
            let options: [StatusOption]
            if (kind == "status" || kind == "select"),
               let config = value[kind] as? [String: Any], let values = config["options"] as? [[String: Any]] {
                options = values.compactMap { option in
                    guard let id = option["id"] as? String, let name = option["name"] as? String else { return nil }
                    return StatusOption(id: id, name: name)
                }
            } else { options = [] }
            return Property(id: id, name: name, kind: kind, options: options)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let title = plainText(database["title"]) ?? "Notion 数据库"
        return Schema(title: title, dataSourceID: sourceID, properties: properties)
    }

    static func inspect(_ subscription: CalendarSubscription) async throws -> Schema {
        guard let token = loadToken(subscriptionID: subscription.id) else {
            throw ServiceError.http(401, "找不到已保存的 Notion 令牌")
        }
        return try await inspect(databaseInput: subscription.url, token: token)
    }

    static func saveToken(_ token: String, subscriptionID: UUID) throws {
        let account = subscriptionID.uuidString
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        let add = query.merging([
            kSecValueData as String: Data(token.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ], uniquingKeysWith: { _, new in new })
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else { throw ServiceError.http(Int(result), "无法安全保存令牌") }
    }

    static func deleteToken(subscriptionID: UUID) {
        SecItemDelete(keychainQuery(subscriptionID) as CFDictionary)
    }

    /// Creates a page from Shortcuts using the subscription's configured title
    /// and date fields plus up to several user-selected arbitrary properties.
    /// The token remains in Keychain and is never exposed to Shortcuts.
    @MainActor
    static func createTask(
        subscriptionID: UUID,
        title: String,
        date: Date,
        allDay: Bool,
        propertyValues: [ShortcutPropertyValue],
        in context: ModelContext
    ) async throws {
        let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
        guard let subscription = subscriptions.first(where: { $0.id == subscriptionID }),
              subscription.source == source,
              let sourceID = subscription.notionDataSourceID,
              let titleID = subscription.notionTitlePropertyID,
              let dateID = subscription.notionDatePropertyID,
              let token = loadToken(subscriptionID: subscriptionID)
        else { throw ServiceError.missingConfiguration }

        let schema = try await inspect(subscription)
        let byID = Dictionary(uniqueKeysWithValues: schema.properties.map { ($0.id, $0) })
        var properties: [String: Any] = [
            titleID: ["title": [["text": ["content": title]]]],
            dateID: ["date": ["start": notionDateString(date, minute: minuteOfDay(date), allDay: allDay)]]
        ]
        for item in propertyValues where item.propertyID != titleID && item.propertyID != dateID {
            guard let property = byID[item.propertyID] else { continue }
            properties[property.id] = try shortcutWriteValue(item.value, for: property)
        }

        _ = try await request(
            path: "pages",
            method: "POST",
            body: [
                "parent": ["type": "data_source_id", "data_source_id": sourceID],
                "properties": properties
            ],
            token: token
        )
        // Make the new page available in TimeLog immediately when it matches
        // the subscription filter. This runs after Notion has acknowledged the
        // create, so the shortcut does not race a partially-created page.
        await sync(subscription, in: context)
    }

    private static func shortcutWriteValue(_ raw: String, for property: Property) throws -> [String: Any] {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch property.kind {
        case "rich_text":
            return ["rich_text": [["text": ["content": value]]]]
        case "number":
            guard let number = Double(value) else { throw ServiceError.http(400, "\(property.name) 需要填写数字") }
            return ["number": number]
        case "checkbox":
            let truthy = ["1", "true", "yes", "y", "是", "完成", "勾选"].contains(value.lowercased())
            return ["checkbox": truthy]
        case "status":
            return ["status": ["name": value]]
        case "select":
            return ["select": ["name": value]]
        case "multi_select":
            let names = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return ["multi_select": names.map { ["name": $0] }]
        case "date":
            return ["date": ["start": value]]
        case "url", "email", "phone_number":
            return [property.kind: value]
        default:
            throw ServiceError.unsupportedProperty(property.displayName)
        }
    }

    private static func minuteOfDay(_ date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    // MARK: Sync

    @MainActor
    static func sync(_ subscription: CalendarSubscription, in context: ModelContext) async {
        guard let token = loadToken(subscriptionID: subscription.id) else {
            subscription.lastError = "找不到 Notion 令牌，请重新连接"
            try? context.save()
            return
        }
        guard let sourceID = subscription.notionDataSourceID,
              let titleID = subscription.notionTitlePropertyID,
              let dateID = subscription.notionDatePropertyID
        else {
            subscription.lastError = ServiceError.missingConfiguration.localizedDescription
            try? context.save()
            return
        }
        do {
            let pages = try await query(sourceID: sourceID, filterJSON: subscription.notionFilterJSON, token: token)
            apply(pages: pages, subscription: subscription, titleID: titleID, dateID: dateID, in: context)
            subscription.lastFetched = .now
            subscription.lastError = nil
            try? context.save()
            AppGroup.markDataChanged()
        } catch {
            subscription.lastError = error.localizedDescription
            try? context.save()
        }
    }

    @MainActor
    private static func apply(
        pages: [[String: Any]], subscription: CalendarSubscription, titleID: String, dateID: String, in context: ModelContext
    ) {
        let existing = ((try? context.fetch(FetchDescriptor<SubscribedTodo>())) ?? [])
            .filter { $0.subscriptionID == subscription.id }
        // A previous interrupted refresh (or an older app build that did not
        // persist `remotePageID`) can leave two local rows for one Notion
        // page. Updating only the first one creates a visible ghost at the old
        // time, so choose one canonical row and remove the duplicates.
        let rowsByPage = Dictionary(grouping: existing.compactMap { row in
            pageID(for: row).map { ($0, row) }
        }, by: \.0)
        var byPage: [String: SubscribedTodo] = [:]
        var duplicateRowIDs = Set<UUID>()
        for (pageID, pairs) in rowsByPage {
            let rows = pairs.map { $0.1 }.sorted {
                // Prefer the row already carrying the explicit modern ID over
                // a legacy row inferred from its uid.
                $0.remotePageID.isEmpty && !$1.remotePageID.isEmpty
            }
            guard let canonical = rows.first else { continue }
            byPage[pageID] = canonical
            duplicateRowIDs.formUnion(rows.dropFirst().map(\.id))
        }
        var seen = Set<String>()

        for page in pages {
            guard let pageID = page["id"] as? String,
                  let properties = page["properties"] as? [String: Any],
                  let dateValue = property(withID: dateID, in: properties),
                  let date = parseDate(dateValue)
            else { continue }
            seen.insert(pageID)
            let title = property(withID: titleID, in: properties).flatMap(plainText) ?? "无标题待办"
            let detailValues = selectedDetailValues(
                in: properties, selectedIDs: subscription.notionDetailPropertyIDs
            )
            let remoteCompletion = completionState(in: properties, subscription: subscription)
            let span = minutes(for: date)
            let remoteEndDay = date.end.map { Calendar.current.startOfDay(for: $0) }
            if let row = byPage[pageID] {
                // Migrate legacy rows whose page ID was previously stored only
                // in their uid, so future refreshes have one stable identity.
                row.remotePageID = pageID
                row.title = title
                row.notionDetailValues = detailValues
                // When a completion property is configured, Notion is the
                // source of truth during every refresh. A subscription without
                // one keeps its local checkbox instead of being reset.
                if let isDone = remoteCompletion {
                    row.done = isDone
                    row.completedAt = isDone ? (row.completedAt ?? .now) : nil
                }
                // Only suppress a response while the local PATCH is actually
                // outstanding. Once it completes, a manual refresh must
                // immediately accept later edits made in Notion; the former
                // two-minute grace period made those edits look stale.
                if !row.isNotionDateUpdatePending {
                    row.date = Calendar.current.startOfDay(for: date.start)
                    row.dayKey = PlanCompletion.dayKey(for: date.start)
                    row.startMin = span.start
                    row.endMin = span.end
                    row.endDate = remoteEndDay
                    row.isAllDay = date.isAllDay
                    row.notionDateChangeAt = nil
                }
            } else {
                let row = SubscribedTodo(
                    uid: "notion:\(pageID)", subscriptionID: subscription.id, title: title,
                    date: date.start, startMin: span.start, endMin: span.end, endDate: remoteEndDay, isAllDay: date.isAllDay,
                    done: remoteCompletion ?? false,
                    url: (page["url"] as? String) ?? ""
                )
                row.remotePageID = pageID
                row.notionDetailValues = detailValues
                context.insert(row)
            }
        }
        for row in existing {
            let rowPageID = pageID(for: row)
            if duplicateRowIDs.contains(row.id) || rowPageID.map({ !seen.contains($0) }) ?? true {
                context.delete(row)
            }
        }
    }

    /// Supports rows created by early builds that used `notion:<page-id>` as
    /// their uid before `remotePageID` was persisted separately.
    private static func pageID(for row: SubscribedTodo) -> String? {
        if !row.remotePageID.isEmpty { return row.remotePageID }
        guard row.uid.hasPrefix("notion:") else { return nil }
        let id = String(row.uid.dropFirst("notion:".count))
        return id.isEmpty ? nil : id
    }

    /// Called after the local UI has already updated. It intentionally runs as
    /// an async task so a checkbox never waits on the network.
    @MainActor
    static func pushCompletion(for todo: SubscribedTodo, in context: ModelContext) {
        guard !todo.remotePageID.isEmpty else { return }
        let subscriptionID = todo.subscriptionID
        let pageID = todo.remotePageID
        let done = todo.done
        Task { @MainActor in
            let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
            guard let subscription = subscriptions.first(where: { $0.id == subscriptionID }),
                  subscription.source == source,
                  let propertyID = subscription.notionCompletionPropertyID,
                  let kind = subscription.notionCompletionKind,
                  let token = loadToken(subscriptionID: subscriptionID)
            else { return }
            do {
                let value: [String: Any]
                if kind == "checkbox" {
                    value = ["checkbox": done]
                } else if kind == "status", let completed = subscription.notionCompletedStatusID {
                    // When unchecking a status task, clear its status rather
                    // than guessing which non-complete state the user wants.
                    value = ["status": done ? ["id": completed] : NSNull()]
                } else { return }
                _ = try await request(path: "pages/\(pageID)", method: "PATCH", body: ["properties": [propertyID: value]], token: token)
            } catch {
                subscription.lastError = "Notion 回写失败：\(error.localizedDescription)"
                try? context.save()
            }
        }
    }

    /// Writes a user-adjusted Notion task date without holding the editing UI.
    @MainActor
    static func pushDate(for todo: SubscribedTodo, in context: ModelContext) {
        guard !todo.remotePageID.isEmpty else { return }
        // The plan grid only represents a concrete slot within one local day.
        // Collapse a formerly cross-day, all-day Notion task before sending
        // the update, so neither its local cover range nor Notion's `end`
        // value can leave all-day ghosts on later dates.
        if !todo.isAllDay {
            todo.endDate = Calendar.current.startOfDay(for: todo.date)
        }
        todo.isNotionDateUpdatePending = true
        todo.notionDateChangeAt = .now
        try? context.save()
        let subscriptionID = todo.subscriptionID
        let pageID = todo.remotePageID
        let start = notionDateString(todo.date, minute: todo.startMin, allDay: todo.isAllDay)
        // Preserve the complete range, not just its first day. Previously a
        // detail-page edit wrote `date` but discarded `endDate`, so the next
        // refresh made a multi-day task appear to vanish from later days.
        let rangeEnd = todo.endDate ?? todo.date
        let end: String? = todo.isAllDay
            ? (Calendar.current.isDate(rangeEnd, inSameDayAs: todo.date)
                ? nil
                : notionDateString(rangeEnd, minute: 0, allDay: true))
            : notionDateString(rangeEnd, minute: todo.endMin % 1440, allDay: false)
        Task { @MainActor in
            let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
            guard let subscription = subscriptions.first(where: { $0.id == subscriptionID }),
                  subscription.source == source,
                  let propertyID = subscription.notionDatePropertyID,
                  let token = loadToken(subscriptionID: subscriptionID)
            else { return }
            do {
                var date: [String: Any] = ["start": start]
                if let end { date["end"] = end }
                _ = try await request(path: "pages/\(pageID)", method: "PATCH", body: ["properties": [propertyID: ["date": date]]], token: token)
                todo.isNotionDateUpdatePending = false
                // Once Notion acknowledged the PATCH, a manually requested
                // refresh should accept any newer edit made in Notion instead
                // of holding the old local block for the full grace period.
                todo.notionDateChangeAt = nil
                try? context.save()
            } catch {
                todo.isNotionDateUpdatePending = false
                todo.notionDateChangeAt = nil
                subscription.lastError = "Notion 时间回写失败：\(error.localizedDescription)"
                try? context.save()
            }
        }
    }

    /// Writes only the title property. This uses the property ID selected when
    /// configuring the subscription, so a renamed Notion field remains safe.
    @MainActor
    static func pushTitle(for todo: SubscribedTodo, in context: ModelContext) {
        guard !todo.remotePageID.isEmpty else { return }
        let subscriptionID = todo.subscriptionID
        let pageID = todo.remotePageID
        let title = todo.title
        Task { @MainActor in
            let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
            guard let subscription = subscriptions.first(where: { $0.id == subscriptionID }),
                  subscription.source == source,
                  let propertyID = subscription.notionTitlePropertyID,
                  let token = loadToken(subscriptionID: subscriptionID)
            else { return }
            do {
                let value: [String: Any] = ["title": [["text": ["content": title]]]]
                _ = try await request(path: "pages/\(pageID)", method: "PATCH", body: ["properties": [propertyID: value]], token: token)
            } catch {
                subscription.lastError = "Notion 标题回写失败：\(error.localizedDescription)"
                try? context.save()
            }
        }
    }

    /// Writes the aggregate duration of closed actual blocks linked to one
    /// Notion task. Calls are deliberately made only when a link is created or
    /// a linked running block ends, never on the per-second timer refresh.
    @MainActor
    static func syncActualDuration(for entry: TimeEntry, in context: ModelContext) {
        guard entry.endTs != nil,
              let uid = entry.linkedSubscribedTodoUID,
              let todo = ((try? context.fetch(FetchDescriptor<SubscribedTodo>())) ?? [])
                .first(where: { $0.uid == uid }),
              !todo.remotePageID.isEmpty
        else { return }
        let entries = (try? context.fetch(FetchDescriptor<TimeEntry>())) ?? []
        let totalMinutes = entries
            .filter { $0.linkedSubscribedTodoUID == uid }
            .reduce(0.0) { total, item in
                total + max(0, (item.endTs ?? item.startTs).timeIntervalSince(item.startTs) / 60)
            }
        pushActualDuration(for: todo, minutes: totalMinutes, in: context)
    }

    @MainActor
    private static func pushActualDuration(for todo: SubscribedTodo, minutes: Double, in context: ModelContext) {
        let subscriptionID = todo.subscriptionID
        let pageID = todo.remotePageID
        Task { @MainActor in
            let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
            guard let subscription = subscriptions.first(where: { $0.id == subscriptionID }),
                  subscription.source == source,
                  let propertyID = subscription.notionActualDurationPropertyID,
                  let token = loadToken(subscriptionID: subscriptionID)
            else { return }
            do {
                _ = try await request(
                    path: "pages/\(pageID)", method: "PATCH",
                    body: ["properties": [propertyID: ["number": minutes]]], token: token
                )
            } catch {
                subscription.lastError = "Notion 实际用时回写失败：\(error.localizedDescription)"
                try? context.save()
            }
        }
    }

    /// Removes the local row immediately and sends the corresponding Notion
    /// page to Trash in the background. A failed remote request is surfaced on
    /// the subscription in Settings, rather than leaving a phantom local row.
    @MainActor
    static func deletePage(for todo: SubscribedTodo, in context: ModelContext) {
        guard !todo.remotePageID.isEmpty else { return }
        let subscriptionID = todo.subscriptionID
        let pageID = todo.remotePageID
        context.delete(todo)
        WidgetRefresher.saveAndSyncWidgets(context)
        AppGroup.markDataChanged()

        Task { @MainActor in
            let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
            guard let subscription = subscriptions.first(where: { $0.id == subscriptionID }),
                  subscription.source == source,
                  let token = loadToken(subscriptionID: subscriptionID)
            else { return }
            do {
                // Notion's API moves pages to Trash, matching its reversible
                // delete action in the Notion interface.
                _ = try await request(
                    path: "pages/\(pageID)", method: "PATCH",
                    body: ["in_trash": true], token: token
                )
            } catch {
                subscription.lastError = "Notion 删除失败：\(error.localizedDescription)"
                try? context.save()
            }
        }
    }

    // MARK: HTTP + parsing

    private static func query(sourceID: String, filterJSON: String?, token: String) async throws -> [[String: Any]] {
        var result: [[String: Any]] = []
        var cursor: String?
        repeat {
            var body: [String: Any] = ["page_size": 100]
            if let cursor { body["start_cursor"] = cursor }
            if let filterJSON, let data = filterJSON.data(using: .utf8),
               let filter = try? JSONSerialization.jsonObject(with: data) {
                body["filter"] = filter
            }
            let page = try await request(path: "data_sources/\(sourceID)/query", method: "POST", body: body, token: token)
            result += (page["results"] as? [[String: Any]]) ?? []
            cursor = page["has_more"] as? Bool == true ? page["next_cursor"] as? String : nil
        } while cursor != nil
        return result
    }

    private static func request(path: String, method: String = "GET", body: [String: Any]? = nil, token: String) async throws -> [String: Any] {
        var request = URLRequest(url: api.appending(path: path))
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(version, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            throw ServiceError.http(http.statusCode, (json["message"] as? String) ?? "请求失败")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ServiceError.invalidResponse }
        return json
    }

    private static func databaseID(from input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = "[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}|[0-9a-fA-F]{32}"
        guard let range = text.range(of: pattern, options: .regularExpression) else { return nil }
        return String(text[range])
    }

    private static func property(withID id: String, in properties: [String: Any]) -> Any? {
        properties.values.first { ($0 as? [String: Any])?["id"] as? String == id }
    }

    /// Maps the completion configuration used for Notion write-back back into
    /// TimeLog's local completion state during every fetch.
    private static func completionState(
        in properties: [String: Any], subscription: CalendarSubscription
    ) -> Bool? {
        guard let propertyID = subscription.notionCompletionPropertyID,
              let kind = subscription.notionCompletionKind,
              let property = property(withID: propertyID, in: properties) as? [String: Any]
        else { return nil }
        if kind == "checkbox" { return (property["checkbox"] as? Bool) == true }
        if kind == "status",
           let selectedID = subscription.notionCompletedStatusID,
           let status = property["status"] as? [String: Any] {
            return status["id"] as? String == selectedID
        }
        return nil
    }

    private static func plainText(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let array = value as? [[String: Any]] {
            return array.compactMap { $0["plain_text"] as? String }.joined()
        }
        if let property = value as? [String: Any] {
            for key in ["title", "rich_text"] {
                if let result = plainText(property[key]), !result.isEmpty { return result }
            }
        }
        return nil
    }

    /// Converts selected Notion property values into a compact local display
    /// model. Unknown future property types fall back to useful scalar fields
    /// instead of interrupting a calendar refresh.
    private static func selectedDetailValues(
        in properties: [String: Any], selectedIDs: [String]
    ) -> [NotionDetailPropertyValue] {
        selectedIDs.compactMap { id in
            guard let pair = properties.first(where: {
                ($0.value as? [String: Any])?["id"] as? String == id
            }), let property = pair.value as? [String: Any]
            else { return nil }
            return NotionDetailPropertyValue(id: id, name: pair.key, value: detailText(property))
        }
    }

    private static func detailText(_ property: [String: Any]) -> String {
        let kind = property["type"] as? String ?? ""
        let value = property[kind]
        if kind == "title" || kind == "rich_text" { return plainText(value) ?? "—" }
        if kind == "checkbox" { return (value as? Bool) == true ? "已勾选" : "未勾选" }
        if kind == "date", let date = value as? [String: Any] {
            let start = date["start"] as? String ?? ""
            let end = date["end"] as? String
            return end.map { "\(start) – \($0)" } ?? (start.isEmpty ? "—" : start)
        }
        if kind == "status" || kind == "select", let dictionary = value as? [String: Any] {
            return (dictionary["name"] as? String) ?? "—"
        }
        if kind == "multi_select", let values = value as? [[String: Any]] {
            let names = values.compactMap { $0["name"] as? String }
            return names.isEmpty ? "—" : names.joined(separator: "、")
        }
        if kind == "people", let values = value as? [[String: Any]] {
            let names = values.compactMap { ($0["name"] as? String) ?? (($0["person"] as? [String: Any])?["email"] as? String) }
            return names.isEmpty ? "—" : names.joined(separator: "、")
        }
        if kind == "relation", let values = value as? [[String: Any]] {
            return values.isEmpty ? "—" : "关联 \(values.count) 项"
        }
        if let scalar = scalarText(value) { return scalar }
        return "—"
    }

    private static func scalarText(_ value: Any?) -> String? {
        if let text = value as? String, !text.isEmpty { return text }
        if let number = value as? NSNumber { return number.stringValue }
        if let dictionary = value as? [String: Any] {
            for key in ["name", "plain_text", "content", "email", "url", "phone_number", "number", "boolean"] {
                if let result = scalarText(dictionary[key]) { return result }
            }
        }
        if let values = value as? [[String: Any]] {
            let texts = values.compactMap(scalarText)
            return texts.isEmpty ? nil : texts.joined(separator: "、")
        }
        return nil
    }

    private struct NotionDate { let start: Date; let end: Date?; let isAllDay: Bool }
    private static func parseDate(_ value: Any) -> NotionDate? {
        guard let property = value as? [String: Any], let raw = property["date"] as? [String: Any],
              let startText = raw["start"] as? String, let start = parseISODate(startText)
        else { return nil }
        let end = (raw["end"] as? String).flatMap(parseISODate)
        return NotionDate(start: start, end: end, isAllDay: !startText.contains("T"))
    }

    /// Notion sends `2026-08-15T09:30:00.000+08:00` for a date with a time —
    /// note the milliseconds, which a default `ISO8601DateFormatter` refuses.
    /// It used to fail here and the whole row was skipped, so every task with
    /// an actual time silently never arrived while date-only rows did.
    static func parseISODate(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: text) { return date }

        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }

        let dayOnly = DateFormatter()
        dayOnly.locale = Locale(identifier: "en_US_POSIX")
        dayOnly.dateFormat = "yyyy-MM-dd"
        return dayOnly.date(from: text)
    }

    private static func minutes(for date: NotionDate) -> (start: Int, end: Int) {
        guard !date.isAllDay else { return (0, 1440) }
        let dayStart = Calendar.current.startOfDay(for: date.start)
        let start = max(0, min(1439, Int(date.start.timeIntervalSince(dayStart) / 60)))
        guard let endDate = date.end else { return (start, min(1440, start + 60)) }
        let endDay = Calendar.current.startOfDay(for: endDate)
        if endDay != dayStart {
            // It is valid for the final-day clock time to be lower than the
            // start-day clock time (e.g. 22:00 → next day 08:00). The plan
            // renderer splits this range before it reaches a GridBlock.
            return (start, max(1, min(1440, Int(endDate.timeIntervalSince(endDay) / 60))))
        }
        let end = Int(endDate.timeIntervalSince(dayStart) / 60)
        return (start, max(start + 1, min(1440, end)))
    }

    private static func notionDateString(_ day: Date, minute: Int, allDay: Bool) -> String {
        if allDay { return day.formatted(.iso8601.year().month().day()) }
        let date = Calendar.current.date(byAdding: .minute, value: minute, to: Calendar.current.startOfDay(for: day)) ?? day
        return ISO8601DateFormatter().string(from: date)
    }

    private static func keychainQuery(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: id.uuidString]
    }

    private static func loadToken(subscriptionID: UUID) -> String? {
        var query = keychainQuery(subscriptionID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
