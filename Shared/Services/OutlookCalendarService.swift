import Foundation
import Security
import SwiftData

/// Shared Microsoft Graph plumbing for read-only Outlook calendar mirrors.
/// Authentication is deliberately kept in the app target; this service only
/// stores refresh tokens in Keychain and turns Graph events into our existing
/// `ICSEvent` shape so completion handling stays identical to ICS feeds.
enum OutlookCalendarService {
    static let clientIDKey = "outlookCalendarClientID"
    private static let keychainService = "com.homarr.timelog.outlook-calendar"
    private static let keychainAccount = "primary-refresh-token"
    private static let graphBase = URL(string: "https://graph.microsoft.com/v1.0")!

    struct Token: Codable {
        var accessToken: String
        var refreshToken: String?
        var expiresAt: Date
    }

    enum Error: LocalizedError {
        case notConnected
        case missingClientID
        case invalidResponse
        case http(Int, String)

        var errorDescription: String? {
            switch self {
            case .notConnected: return "尚未登录 Outlook"
            case .missingClientID: return "请先填写 Microsoft App Client ID"
            case .invalidResponse: return "Outlook 返回的数据无法读取"
            case .http(let code, let message): return "Outlook 返回 \(code)：\(message)"
            }
        }
    }

    static var clientID: String {
        get { UserDefaults(suiteName: AppGroup.id)?.string(forKey: clientIDKey) ?? "" }
        set { UserDefaults(suiteName: AppGroup.id)?.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: clientIDKey) }
    }

    static var isConnected: Bool { loadToken() != nil }

    static func save(token: Token) throws {
        let data = try JSONEncoder().encode(token)
        SecItemDelete(query as CFDictionary)
        let add: [String: Any] = query.merging([
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ], uniquingKeysWith: { _, new in new })
        let result = SecItemAdd(add as CFDictionary, nil)
        guard result == errSecSuccess else { throw KeychainError(status: result) }
    }

    static func disconnect() {
        SecItemDelete(query as CFDictionary)
    }

    static func accessToken(session: URLSession = .shared) async throws -> String {
        guard var token = loadToken() else { throw Error.notConnected }
        if token.expiresAt > .now.addingTimeInterval(60) { return token.accessToken }
        guard let refreshToken = token.refreshToken, !clientID.isEmpty else {
            throw Error.notConnected
        }

        var request = URLRequest(url: URL(string: "https://login.microsoftonline.com/common/oauth2/v2.0/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form([
            "client_id": clientID,
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "scope": "openid profile offline_access User.Read Calendars.Read"
        ])
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        let result = try JSONDecoder().decode(TokenResponse.self, from: data)
        token = Token(
            accessToken: result.accessToken,
            refreshToken: result.refreshToken ?? refreshToken,
            expiresAt: .now.addingTimeInterval(TimeInterval(result.expiresIn))
        )
        try save(token: token)
        return token.accessToken
    }

    @MainActor
    static func sync(
        _ subscription: CalendarSubscription,
        in context: ModelContext,
        calendar: Calendar = .current,
        session: URLSession = .shared
    ) async {
        do {
            let token = try await accessToken(session: session)
            let range = CalendarSubscriptionService.window(calendar: calendar)
            let events = try await fetchEvents(
                calendarID: subscription.outlookCalendarID,
                range: range,
                token: token,
                session: session
            )
            CalendarSubscriptionService.apply(events: events, to: subscription, in: context, calendar: calendar)
            subscription.lastFetched = .now
            subscription.lastError = nil
            try? context.save()
            AppGroup.markDataChanged()
        } catch {
            subscription.lastError = error.localizedDescription
            try? context.save()
        }
    }

    static func fetchEvents(
        calendarID: String?,
        range: ClosedRange<Date>,
        token: String,
        session: URLSession = .shared
    ) async throws -> [ICSEvent] {
        let start = ISO8601DateFormatter().string(from: range.lowerBound)
        let end = ISO8601DateFormatter().string(from: range.upperBound)
        let path: String
        if let calendarID, calendarID != "default" {
            path = "/me/calendars/\(calendarID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? calendarID)/calendarView"
        } else {
            path = "/me/calendarView"
        }
        var components = URLComponents(url: graphBase.appending(path: path), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "startDateTime", value: start),
            URLQueryItem(name: "endDateTime", value: end),
            URLQueryItem(name: "$select", value: "id,seriesMasterId,subject,start,end,isAllDay,location,bodyPreview,webLink"),
            URLQueryItem(name: "$top", value: "1000")
        ]
        var request = URLRequest(url: components.url!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("outlook.timezone=\"UTC\"", forHTTPHeaderField: "Prefer")
        let (data, response) = try await session.data(for: request)
        try check(response, data: data)
        let page = try JSONDecoder().decode(EventPage.self, from: data)
        return page.value.compactMap { event -> ICSEvent? in
            guard let start = parseGraphDate(event.start.dateTime, timeZone: event.start.timeZone),
                  let end = parseGraphDate(event.end.dateTime, timeZone: event.end.timeZone)
            else { return nil }
            return ICSEvent(
                uid: "outlook:\(event.id)",
                summary: event.subject?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "无标题日程",
                start: start,
                end: end,
                isAllDay: event.isAllDay ?? false,
                recurrenceID: event.seriesMasterId.map { "outlook:\($0)" },
                location: event.location?.displayName ?? "",
                notes: event.bodyPreview ?? "",
                url: event.webLink ?? ""
            )
        }
    }

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychainService, kSecAttrAccount as String: keychainAccount]
    }

    private static func loadToken() -> Token? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return try? JSONDecoder().decode(Token.self, from: data)
    }

    private static func form(_ values: [String: String]) -> Data? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        return values.map { key, value in
            "\(key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
        }.joined(separator: "&").data(using: .utf8)
    }

    private static func check(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { throw Error.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(GraphError.self, from: data).error.message) ?? "请求失败"
            throw Error.http(http.statusCode, message)
        }
    }

    private static func parseGraphDate(_ value: String, timeZone: String?) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFraction.date(from: value) ?? ISO8601DateFormatter().date(from: value) {
            return date
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(identifier: timeZone ?? "UTC") ?? .gmt
        formatter.dateFormat = value.contains(".") ? "yyyy-MM-dd'T'HH:mm:ss.SSSSSSS" : "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.date(from: value)
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Int
    enum CodingKeys: String, CodingKey { case accessToken = "access_token", refreshToken = "refresh_token", expiresIn = "expires_in" }
}

private struct EventPage: Decodable { let value: [GraphEvent] }
private struct GraphEvent: Decodable {
    let id: String
    let seriesMasterId: String?
    let subject: String?
    let start: GraphDateTime
    let end: GraphDateTime
    let isAllDay: Bool?
    let location: GraphLocation?
    let bodyPreview: String?
    let webLink: String?
}
private struct GraphLocation: Decodable { let displayName: String? }
private struct GraphDateTime: Decodable { let dateTime: String; let timeZone: String? }
private struct GraphError: Decodable { let error: GraphErrorBody }
private struct GraphErrorBody: Decodable { let message: String }
private struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? { "无法安全保存 Outlook 登录信息（\(status)）" }
}
private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
