import XCTest

final class StubURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let handler = StubURLProtocol.handler else { return }
        let (response, data) = handler(request)
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class WebDAVClientTests: XCTestCase {
    func makeStubbedSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSession(configuration: config)
    }

    func testBackupSendsPUTWithBasicAuthAndJSONBody() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/timelog-backup.json"))
        let payload = BackupPayload(
            categories: [BackupPayload.CategoryDTO(id: UUID(), name: "创作", colorHex: "#E2637A", sortOrder: 0)],
            entries: []
        )

        var capturedRequest: URLRequest?
        StubURLProtocol.handler = { request in
            capturedRequest = request
            let response = HTTPURLResponse(url: url, statusCode: 201, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }

        try await WebDAVClient.backup(payload, to: url, username: "u", password: "p", session: makeStubbedSession())

        XCTAssertEqual(capturedRequest?.httpMethod, "PUT")
        let auth = try XCTUnwrap(capturedRequest?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(auth.hasPrefix("Basic "))
    }

    func testRestoreParsesReturnedPayload() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/timelog-backup.json"))
        let categoryId = UUID()
        let json = """
        {"categories":[{"id":"\(categoryId.uuidString)","name":"创作","colorHex":"#E2637A","sortOrder":0}],"entries":[]}
        """.data(using: .utf8)!

        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json)
        }

        let payload = try await WebDAVClient.restore(from: url, username: "u", password: "p", session: makeStubbedSession())
        XCTAssertEqual(payload.categories.count, 1)
        XCTAssertEqual(payload.categories.first?.name, "创作")
    }
}
