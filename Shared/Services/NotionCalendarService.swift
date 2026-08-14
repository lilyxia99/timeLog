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

        var errorDescription: String? {
            switch self {
            case .invalidDatabaseLink: return "请粘贴 Notion 数据库链接或数据库 ID"
            case .noDataSource: return "这个数据库没有可读取的数据源"
            case .invalidResponse: return "Notion 返回的数据无法读取"
            case .http(let code, let message): return "Notion 返回 \(code)：\(message)"
            case .missingConfiguration: return "请先选择标题和日期 property"
            }
        }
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
        let byPage = Dictionary(existing.compactMap { row in
            let id = row.remotePageID.isEmpty ? nil : row.remotePageID
            return id.map { ($0, row) }
        }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()

        for page in pages {
            guard let pageID = page["id"] as? String,
                  let properties = page["properties"] as? [String: Any],
                  let dateValue = property(withID: dateID, in: properties),
                  let date = parseDate(dateValue)
            else { continue }
            seen.insert(pageID)
            let title = property(withID: titleID, in: properties).flatMap(plainText) ?? "无标题待办"
            let span = minutes(for: date)
            if let row = byPage[pageID] {
                row.title = title
                // A drag in the plan view writes the new date back
                // asynchronously. Do not let a refresh that beats the PATCH
                // response snap the block back to its previous position.
                if !row.isNotionDateUpdatePending {
                    row.date = Calendar.current.startOfDay(for: date.start)
                    row.dayKey = PlanCompletion.dayKey(for: date.start)
                    row.startMin = span.start
                    row.endMin = span.end
                    row.isAllDay = date.isAllDay
                }
            } else {
                let row = SubscribedTodo(
                    uid: "notion:\(pageID)", subscriptionID: subscription.id, title: title,
                    date: date.start, startMin: span.start, endMin: span.end, isAllDay: date.isAllDay,
                    url: (page["url"] as? String) ?? ""
                )
                row.remotePageID = pageID
                context.insert(row)
            }
        }
        for row in existing where !seen.contains(row.remotePageID) { context.delete(row) }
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
        todo.isNotionDateUpdatePending = true
        try? context.save()
        let subscriptionID = todo.subscriptionID
        let pageID = todo.remotePageID
        let start = notionDateString(todo.date, minute: todo.startMin, allDay: todo.isAllDay)
        let end = todo.isAllDay ? nil : notionDateString(todo.date, minute: todo.endMin % 1440, allDay: false)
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
                try? context.save()
            } catch {
                todo.isNotionDateUpdatePending = false
                subscription.lastError = "Notion 时间回写失败：\(error.localizedDescription)"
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
        let end = date.end.map { Int($0.timeIntervalSince(dayStart) / 60) } ?? start + 60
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
