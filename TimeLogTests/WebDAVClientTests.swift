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

        var capturedPutRequest: URLRequest?
        let expectedData = try BackupExporter.data(for: payload, format: .json)
        StubURLProtocol.handler = { request in
            if request.httpMethod == "PUT" {
                capturedPutRequest = request
            }
            let response = HTTPURLResponse(
                url: url,
                statusCode: request.httpMethod == "PUT" ? 201 : 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, request.httpMethod == "GET" ? expectedData : Data())
        }

        try await WebDAVClient.backup(payload, to: url, username: "u", password: "p", session: makeStubbedSession())

        XCTAssertEqual(capturedPutRequest?.httpMethod, "PUT")
        let auth = try XCTUnwrap(capturedPutRequest?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(auth.hasPrefix("Basic "))
    }

    func testBackupFailsWhenServerReadbackIsStale() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/timelog-backup.json"))
        let payload = BackupPayload(
            categories: [BackupPayload.CategoryDTO(id: UUID(), name: "最新", colorHex: "#000000", sortOrder: 0)],
            entries: []
        )
        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(
                url: url,
                statusCode: request.httpMethod == "PUT" ? 201 : 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let stale = #"{"categories":[],"entries":[]}"#.data(using: .utf8)!
            return (response, request.httpMethod == "GET" ? stale : Data())
        }

        do {
            try await WebDAVClient.backup(
                payload,
                to: url,
                username: "u",
                password: "p",
                session: makeStubbedSession()
            )
            XCTFail("expected readback verification to fail")
        } catch WebDAVError.verificationFailed {
            // Expected.
        }
    }

    func testRestoreParsesReturnedPayload() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/timelog-backup.json"))
        let categoryId = UUID()
        var capturedRestoreRequest: URLRequest?
        let json = """
        {"categories":[{"id":"\(categoryId.uuidString)","name":"创作","colorHex":"#E2637A","sortOrder":0}],"entries":[]}
        """.data(using: .utf8)!

        StubURLProtocol.handler = { request in
            capturedRestoreRequest = request
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json)
        }

        let payload = try await WebDAVClient.restore(from: url, username: "u", password: "p", session: makeStubbedSession())
        XCTAssertEqual(payload.categories.count, 1)
        XCTAssertEqual(payload.categories.first?.name, "创作")
        XCTAssertEqual(capturedRestoreRequest?.cachePolicy, .reloadIgnoringLocalAndRemoteCacheData)
        XCTAssertEqual(capturedRestoreRequest?.value(forHTTPHeaderField: "Pragma"), "no-cache")
    }

    func testBadStatusErrorMessageIncludesTheActualStatusCode() async throws {
        let url = try XCTUnwrap(URL(string: "https://example.com/timelog-backup.json"))
        let payload = BackupPayload(categories: [], entries: [])

        StubURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (response, Data())
        }

        do {
            try await WebDAVClient.backup(payload, to: url, username: "u", password: "p", session: makeStubbedSession())
            XCTFail("expected badStatus to be thrown")
        } catch {
            // This is the actual regression: without LocalizedError conformance,
            // Swift's default NSError bridging reports the enum case's ordinal
            // index ("error 0") instead of the real HTTP status, which is what
            // the user saw on screen and made the failure undiagnosable.
            XCTAssertTrue(error.localizedDescription.contains("401"), "got: \(error.localizedDescription)")
        }
    }

    func testJSONBackupPreservesRecurringPlanCompletionHistory() throws {
        let planId = UUID()
        let completion = BackupPayload.PlanCompletionDTO(
            id: UUID(),
            planId: planId,
            date: Date(timeIntervalSince1970: 1_752_624_000),
            dayKey: 20260716
        )
        let payload = BackupPayload(
            categories: [],
            entries: [],
            plans: [BackupPayload.PlanDTO(
                id: planId,
                categoryId: nil,
                date: Date(timeIntervalSince1970: 1_752_624_000),
                startMin: 540,
                endMin: 600,
                todo: "每天写作",
                done: false,
                repeatType: PlanRepeatType.daily.rawValue,
                everyN: 1,
                weekdayMask: 0,
                monthlyDay: 1,
                monthlyNth: 1,
                monthlyWeekday: 1
            )],
            planCompletions: [completion]
        )

        let data = try BackupExporter.data(for: payload, format: .json)
        let restored = try BackupExporter.payload(from: data, format: .json)

        XCTAssertEqual(restored.planCompletions.count, 1)
        XCTAssertEqual(restored.planCompletions.first?.planId, planId)
        XCTAssertEqual(restored.planCompletions.first?.date, completion.date)
        XCTAssertEqual(restored.planCompletions.first?.dayKey, completion.dayKey)
    }

    func testJSONBackupPreservesDailySummaries() throws {
        let summary = BackupPayload.DailySummaryDTO(
            id: UUID(),
            date: Date(timeIntervalSince1970: 1_752_624_000),
            kindRaw: DailySummaryKind.evening.rawValue,
            text: "今天完成了重要的事情"
        )
        let payload = BackupPayload(categories: [], entries: [], dailySummaries: [summary])

        let data = try BackupExporter.data(for: payload, format: .json)
        let restored = try BackupExporter.payload(from: data, format: .json)

        XCTAssertEqual(restored.dailySummaries.count, 1)
        XCTAssertEqual(restored.dailySummaries.first?.kindRaw, DailySummaryKind.evening.rawValue)
        XCTAssertEqual(restored.dailySummaries.first?.text, summary.text)
    }

    func testAutomaticBackupScheduleRunsDailyAndRetriesAfterOneHour() {
        let now = Date(timeIntervalSince1970: 2_000_000)

        XCTAssertTrue(AutomaticBackupSchedule.isDue(
            enabled: true,
            hasConfiguration: true,
            lastSuccess: nil,
            lastAttempt: nil,
            now: now
        ))
        XCTAssertFalse(AutomaticBackupSchedule.isDue(
            enabled: true,
            hasConfiguration: true,
            lastSuccess: now.addingTimeInterval(-25 * 60 * 60),
            lastAttempt: now.addingTimeInterval(-30 * 60),
            now: now
        ))
        XCTAssertTrue(AutomaticBackupSchedule.isDue(
            enabled: true,
            hasConfiguration: true,
            lastSuccess: now.addingTimeInterval(-25 * 60 * 60),
            lastAttempt: now.addingTimeInterval(-61 * 60),
            now: now
        ))
        XCTAssertFalse(AutomaticBackupSchedule.isDue(
            enabled: false,
            hasConfiguration: true,
            lastSuccess: nil,
            lastAttempt: nil,
            now: now
        ))
    }
}
