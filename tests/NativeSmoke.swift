import Foundation

@main
struct NativeSmoke {
    static func main() async throws {
        // Only use the isolated, empty server created by native-smoke.mjs.
        let port = Int(CommandLine.arguments[1])!
        let api = TimeLogSyncClient(origin: URL(string: "http://127.0.0.1:\(port)")!, deviceID: UUID())
        let initial = try await api.read()
        precondition(initial.version == 0 && initial.entries.isEmpty)
        enum Finished: Error { case ok }
        do {
            try await api.observe { version in
                let data = try await api.read()
                precondition(data.version == version)
                switch version {
                case 0: try await api.setTimer(data.categories[0], in: data)
                case 1:
                    precondition(data.running?.category == data.categories[0].id)
                    try await api.setTimer(data.categories[1], in: data)
                case 2:
                    precondition(data.entries.count == 2 && data.entries[0].endTs == data.entries[1].startTs)
                    try await api.setTimer(nil, in: data)
                case 3:
                    precondition(data.running == nil)
                    throw Finished.ok
                default: fatalError()
                }
            }
        } catch Finished.ok { print("PASS Swift HTTP and WebSocket") }
    }
}
