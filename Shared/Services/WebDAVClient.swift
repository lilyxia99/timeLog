import Foundation

struct BackupPayload: Codable {
    struct CategoryDTO: Codable {
        var id: UUID
        var name: String
        var colorHex: String
        var sortOrder: Int
    }
    struct EntryDTO: Codable {
        var id: UUID
        var categoryId: UUID?
        var linkedPlanId: UUID?
        var startTs: Date
        var endTs: Date?
        var notes: String

        init(id: UUID, categoryId: UUID?, linkedPlanId: UUID? = nil, startTs: Date, endTs: Date?, notes: String) {
            self.id = id
            self.categoryId = categoryId
            self.linkedPlanId = linkedPlanId
            self.startTs = startTs
            self.endTs = endTs
            self.notes = notes
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(UUID.self, forKey: .id)
            categoryId = try container.decodeIfPresent(UUID.self, forKey: .categoryId)
            linkedPlanId = try container.decodeIfPresent(UUID.self, forKey: .linkedPlanId)
            startTs = try container.decode(Date.self, forKey: .startTs)
            endTs = try container.decodeIfPresent(Date.self, forKey: .endTs)
            notes = try container.decodeIfPresent(String.self, forKey: .notes) ?? ""
        }
    }
    struct PlanDTO: Codable {
        var id: UUID
        var categoryId: UUID?
        var date: Date
        var startMin: Int
        var endMin: Int
        var todo: String
        var done: Bool
        var repeatType: String
        var everyN: Int
        var weekdayMask: Int
        var monthlyDay: Int
        var monthlyNth: Int
        var monthlyWeekday: Int
    }
    struct MemoDTO: Codable {
        var id: UUID
        var date: Date
        var text: String
        var done: Bool
    }
    struct PlanCompletionDTO: Codable {
        var id: UUID
        var planId: UUID
        var date: Date
        var dayKey: Int? = nil
    }
    struct DailySummaryDTO: Codable {
        var id: UUID
        var date: Date
        var kindRaw: String
        var text: String
    }
    var categories: [CategoryDTO]
    var entries: [EntryDTO]
    var plans: [PlanDTO] = []
    var memos: [MemoDTO] = []
    var planCompletions: [PlanCompletionDTO] = []
    var dailySummaries: [DailySummaryDTO] = []

    init(
        categories: [CategoryDTO],
        entries: [EntryDTO],
        plans: [PlanDTO] = [],
        memos: [MemoDTO] = [],
        planCompletions: [PlanCompletionDTO] = [],
        dailySummaries: [DailySummaryDTO] = []
    ) {
        self.categories = categories
        self.entries = entries
        self.plans = plans
        self.memos = memos
        self.planCompletions = planCompletions
        self.dailySummaries = dailySummaries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        categories = try container.decodeIfPresent([CategoryDTO].self, forKey: .categories) ?? []
        entries = try container.decodeIfPresent([EntryDTO].self, forKey: .entries) ?? []
        plans = try container.decodeIfPresent([PlanDTO].self, forKey: .plans) ?? []
        memos = try container.decodeIfPresent([MemoDTO].self, forKey: .memos) ?? []
        planCompletions = try container.decodeIfPresent([PlanCompletionDTO].self, forKey: .planCompletions) ?? []
        dailySummaries = try container.decodeIfPresent([DailySummaryDTO].self, forKey: .dailySummaries) ?? []
    }
}

enum WebDAVError: LocalizedError {
    case badStatus(Int)
    case invalidResponse
    case verificationFailed

    var errorDescription: String? {
        switch self {
        case .badStatus(let code):
            let reason = HTTPURLResponse.localizedString(forStatusCode: code)
            return "服务器返回状态码 \(code)（\(reason)）"
        case .invalidResponse:
            return "服务器未返回有效的HTTP响应"
        case .verificationFailed:
            return "服务器回读的数据与刚上传的备份不一致，请检查 WebDAV 缓存或同步状态"
        }
    }
}

/// What a transfer is currently doing, so the UI can say more than "please wait".
enum WebDAVPhase: Equatable {
    case uploading
    case verifying
    case downloading

    public var label: String {
        switch self {
        case .uploading: return "上传中"
        case .verifying: return "回读核对中"
        case .downloading: return "下载中"
        }
    }
}

/// Reports transfer progress. `fraction` is 0…1, or nil when the server did
/// not send a content length and only elapsed activity is known.
typealias WebDAVProgressHandler = @Sendable (WebDAVPhase, Double?) -> Void

/// Feeds byte counts from URLSession back out as a fraction.
private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let onProgress: WebDAVProgressHandler

    init(onProgress: @escaping WebDAVProgressHandler) {
        self.onProgress = onProgress
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        guard totalBytesExpectedToSend > 0 else {
            onProgress(.uploading, nil)
            return
        }
        onProgress(.uploading, Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}

enum WebDAVClient {
    /// Generous by design: a self-hosted Nextcloud reached over a VPN can take
    /// far longer than URLSession's 60-second default, which surfaced as
    /// "The request timed out" on backups that were otherwise fine.
    static let requestTimeout: TimeInterval = 180

    /// - Parameter verify: re-downloads the file afterwards and compares it
    ///   byte for byte. Catches a truncated write, but doubles the data sent
    ///   over the wire — which is most of why a backup feels slow on a remote
    ///   server. Off makes backups roughly twice as fast.
    static func backup(
        _ payload: BackupPayload,
        to url: URL,
        username: String,
        password: String,
        session: URLSession = .shared,
        verify: Bool = true,
        onProgress: @escaping WebDAVProgressHandler = { _, _ in }
    ) async throws {
        let backupData = try BackupExporter.data(for: payload, format: format(for: url))
        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        request.httpMethod = "PUT"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(basicAuthHeader(username: username, password: password), forHTTPHeaderField: "Authorization")
        request.setValue(contentType(for: url), forHTTPHeaderField: "Content-Type")
        request.setValue("no-cache, no-store, max-age=0", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        onProgress(.uploading, 0)
        // `upload(for:from:)` streams the body instead of holding it in the
        // request, which is the supported path for large PUTs.
        let (_, response) = try await session.upload(
            for: request,
            from: backupData,
            delegate: UploadProgressDelegate(onProgress: onProgress)
        )
        try assertSuccess(response)
        onProgress(.uploading, 1)

        guard verify else { return }

        let verifiedData = try await downloadFresh(
            from: url,
            username: username,
            password: password,
            session: session,
            phase: .verifying,
            onProgress: onProgress
        )
        guard verifiedData == backupData else {
            throw WebDAVError.verificationFailed
        }
    }

    static func restore(
        from url: URL,
        username: String,
        password: String,
        session: URLSession = .shared,
        onProgress: @escaping WebDAVProgressHandler = { _, _ in }
    ) async throws -> BackupPayload {
        let data = try await downloadFresh(
            from: url,
            username: username,
            password: password,
            session: session,
            phase: .downloading,
            onProgress: onProgress
        )
        return try BackupExporter.payload(from: data, format: format(for: url))
    }

    private static func downloadFresh(
        from url: URL,
        username: String,
        password: String,
        session: URLSession,
        phase: WebDAVPhase = .downloading,
        onProgress: @escaping WebDAVProgressHandler = { _, _ in }
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue(basicAuthHeader(username: username, password: password), forHTTPHeaderField: "Authorization")
        request.setValue("no-cache, no-store, max-age=0", forHTTPHeaderField: "Cache-Control")
        request.setValue("no-cache", forHTTPHeaderField: "Pragma")

        onProgress(phase, 0)
        // Streaming the bytes gives real progress; `data(for:)` would only
        // return once the whole body had arrived.
        let (stream, response) = try await session.bytes(for: request)
        try assertSuccess(response)

        let expected = response.expectedContentLength
        var data = Data()
        if expected > 0 { data.reserveCapacity(Int(expected)) }
        var received: Int64 = 0
        var lastReported = 0.0

        for try await byte in stream {
            data.append(byte)
            received += 1
            guard expected > 0 else { continue }
            let fraction = Double(received) / Double(expected)
            // Reporting every byte would flood the main actor.
            if fraction - lastReported >= 0.01 {
                lastReported = fraction
                onProgress(phase, fraction)
            }
        }
        onProgress(phase, 1)
        return data
    }

    private static func format(for url: URL) -> BackupExporter.Format {
        url.pathExtension.lowercased() == "xlsx" ? .excel : .json
    }

    private static func contentType(for url: URL) -> String {
        format(for: url) == .excel
            ? "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
            : "application/json"
    }

    private static func assertSuccess(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else {
            throw WebDAVError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            throw WebDAVError.badStatus(http.statusCode)
        }
    }

    private static func basicAuthHeader(username: String, password: String) -> String {
        let raw = "\(username):\(password)"
        let encoded = Data(raw.utf8).base64EncodedString()
        return "Basic \(encoded)"
    }
}
