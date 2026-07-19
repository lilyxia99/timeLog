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
        var startTs: Date
        var endTs: Date?
        var notes: String
    }
    var categories: [CategoryDTO]
    var entries: [EntryDTO]
}

enum WebDAVError: Error {
    case badStatus(Int)
}

enum WebDAVClient {
    static func backup(_ payload: BackupPayload, to url: URL, username: String, password: String, session: URLSession = .shared) async throws {
        var request = URLRequest(url: url)
        request.httpMethod = "PUT"
        request.setValue(basicAuthHeader(username: username, password: password), forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        request.httpBody = try encoder.encode(payload)

        let (_, response) = try await session.data(for: request)
        try assertSuccess(response)
    }

    static func restore(from url: URL, username: String, password: String, session: URLSession = .shared) async throws -> BackupPayload {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(basicAuthHeader(username: username, password: password), forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        try assertSuccess(response)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupPayload.self, from: data)
    }

    private static func assertSuccess(_ response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            throw WebDAVError.badStatus(status)
        }
    }

    private static func basicAuthHeader(username: String, password: String) -> String {
        let raw = "\(username):\(password)"
        let encoded = Data(raw.utf8).base64EncodedString()
        return "Basic \(encoded)"
    }
}
