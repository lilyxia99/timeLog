import Foundation

/// An isolated v1 transport. It has no access to SwiftData or the user's subscription tokens.
struct TimeLogSyncClient {
    struct RemoteCategory: Decodable, Identifiable {
        let id: String
        let name: String
        let colorHex: String
    }

    struct Entry: Decodable, Identifiable {
        let id: String
        let category: String
        let startTs: Int64
        let endTs: Int64?
        let notes: String
    }

    struct Snapshot: Decodable {
        let store: String
        let version: Int
        let categories: [RemoteCategory]
        let entries: [Entry]
        var running: Entry? { entries.first { $0.endTs == nil } }
    }

    private struct Response: Decodable { let snapshot: Snapshot }
    enum Failure: Error { case unavailable, conflict }
    let origin: URL
    let deviceID: UUID

    private func request(_ path: String) -> URLRequest {
        var req = URLRequest(url: origin.appendingPathComponent("api/v1/" + path))
        req.timeoutInterval = 8
        req.setValue("native", forHTTPHeaderField: "X-TimeLog-Client")
        return req
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (body, response) = try await URLSession.shared.data(for: request)
        switch (response as? HTTPURLResponse)?.statusCode {
        case 200: return body
        case 409: throw Failure.conflict
        default: throw Failure.unavailable
        }
    }

    func read() async throws -> Snapshot {
        let data = try await send(request("state"))
        return try JSONDecoder().decode(Response.self, from: data).snapshot
    }

    func setTimer(_ category: RemoteCategory?, in snapshot: Snapshot) async throws {
        var fields: [String: Any] = [
            "store": snapshot.store, "version": snapshot.version,
            "operationId": UUID().uuidString.lowercased(), "deviceId": deviceID.uuidString.lowercased(),
            "type": category == nil ? "stop" : "start",
            "at": Int64(Date.now.timeIntervalSince1970 * 1000)
        ]
        if let running = snapshot.running { fields["target"] = running.id }
        else { fields["target"] = NSNull() }
        if let category {
            fields["category"] = category.id
            fields["id"] = UUID().uuidString.lowercased()
        }
        var req = request("commands")
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: fields)
        _ = try await send(req)
    }

    func observe(_ receive: @escaping (Int) async throws -> Void) async throws {
        struct Change: Decodable { let version: Int }
        var req = request("events")
        var url = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)!
        url.scheme = url.scheme == "https" ? "wss" : "ws"
        req.url = url.url
        let socket = URLSession.shared.webSocketTask(with: req)
        socket.resume()
        try await withTaskCancellationHandler {
            defer { socket.cancel(with: .goingAway, reason: nil) }
            while !Task.isCancelled {
                guard case .string(let text) = try await socket.receive() else { continue }
                let change = try JSONDecoder().decode(Change.self, from: Data(text.utf8))
                try await receive(change.version)
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
import SwiftUI

/// Deliberately separate from the real tracking service until initial import is reviewed.
struct LocalSyncPreview: View {
    @Environment(\.scenePhase) private var phase
    @State private var client = TimeLogSyncClient(
        origin: URL(string: "http://127.0.0.1:4317")!, deviceID: UUID()
    )
    @State private var snapshot: TimeLogSyncClient.Snapshot?
    @State private var status = "正在连接"
    @State private var busy = false

    var body: some View {
        List {
            Section("本机测试库 · " + status) {
                Text("只操作 Mac 测试服务，不读写 iPhone 本地记录。")
                if let data = snapshot {
                    if let active = data.running {
                        Text(data.categories.first { $0.id == active.category }?.name ?? "计时中")
                        Text(Date(timeIntervalSince1970: Double(active.startTs) / 1000), style: .timer)
                        Button("停止测试计时") { change(nil, data) }
                    }
                    ForEach(data.categories) { item in
                        Button(item.name) { change(item, data) }
                            .disabled(data.running?.category == item.id)
                    }
                }
            }.disabled(busy)
        }
        .navigationTitle("网页联调")
        .task(id: phase) {
            guard phase == .active else { return }
            while !Task.isCancelled {
                do {
                    snapshot = try await client.read()
                    status = "在线"
                    try await client.observe { version in
                        if version != snapshot?.version {
                            let next = try await client.read()
                            if next.version >= (snapshot?.version ?? 0) { snapshot = next }
                        }
                    }
                } catch {
                    if Task.isCancelled { return }
                    status = "离线，等待重连"
                    snapshot = nil
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    private func change(_ category: TimeLogSyncClient.RemoteCategory?, _ data: TimeLogSyncClient.Snapshot) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await client.setTimer(category, in: data)
                status = "在线"
            } catch TimeLogSyncClient.Failure.conflict {
                status = "其他设备已更改计时"
            } catch {
                status = "请求未确认，请核对记录"
            }
            if let next = try? await client.read(), next.version >= (snapshot?.version ?? 0) {
                snapshot = next
            }
        }
    }
}
#endif
