import SwiftUI
import AppIntents
import ActivityKit
import WidgetKit

struct Category: Codable, Identifiable {
    let id, name, colorHex: String
    var color: Color {
        let n = Int(colorHex.dropFirst(), radix: 16) ?? 0
        return Color(red: Double(n >> 16)/255, green: Double(n >> 8 & 255)/255, blue: Double(n & 255)/255)
    }
}
struct Snapshot: Codable {
    struct Timer: Codable {
        let id, category, name: String
        let startTs: Double
        var start: Date { Date(timeIntervalSince1970: startTs/1000) }
    }
    struct Block: Codable {
        let category: String
        let planned, done: Bool
        let start, end: Double
    }
    struct Goal: Codable {
        let category, name: String
        let amount, value: Double
        let count, maximum: Bool
        let mask: Int
    }
    let version: Int
    let categories: [Category]
    let running: Timer?
    let blocks: [Block]
    let progress: [Goal]
    let day, until: Double
    func color(_ id: String) -> Color { categories.first { $0.id == id }?.color ?? .gray }
}
struct ClockAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        let id, name: String
        let start: Date
    }
}

enum LinkServer {
    static let prefs = UserDefaults(suiteName: "group.com.homarr.timelog.link")!
    static var address: String { prefs.string(forKey: "address") ?? "" }
    static var cache: Snapshot? {
        guard let data = prefs.data(forKey: "snapshot") else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }
    static func web(_ view: String) -> URL? {
        URL(string: address + "?view=" + view)
    }
    static func route(_ view: String) -> URL? { URL(string: "timeloglink://"+view) }

    static func fetch(_ address: String, sunday: Bool) async throws -> Snapshot {
        guard let base = URL(string: address), base.scheme == "https", base.host != nil,
              base.user == nil, base.password == nil, base.query == nil, base.fragment == nil else {
            throw URLError(.badURL)
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = sunday ? 1 : 2
        let day = calendar.startOfDay(for: Date())
        let dates = ["day":day, "until":calendar.date(byAdding:.day,value:1,to:day)!,
                     "week":calendar.dateInterval(of:.weekOfYear,for:day)!.start,
                     "month":calendar.dateInterval(of:.month,for:day)!.start]
        let url = base.appending(path:"api/v1/widget").appending(queryItems:dates.map {
            URLQueryItem(name:$0.key,value:String(Int64($0.value.timeIntervalSince1970.rounded())*1000))
        })
        let (data,response) = try await URLSession.shared.data(for:URLRequest(url:url,timeoutInterval:8))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Snapshot.self,from:data)
    }
    static func update(_ data: Snapshot, start: Bool) async {
        prefs.set(try? JSONEncoder().encode(data),forKey:"snapshot")
        prefs.set(Date(),forKey:"updated")
        prefs.removeObject(forKey:"error")
        let existing = Activity<ClockAttributes>.activities
        guard let timer = data.running else {
            for activity in existing { await activity.end(nil,dismissalPolicy:.immediate) }
            return
        }
        let state = ClockAttributes.ContentState(id:timer.id,name:timer.name,start:timer.start)
        let content = ActivityContent(state:state,staleDate:Date().addingTimeInterval(1800))
        if let current = existing.first {
            await current.update(content)
        } else if start && ActivityAuthorizationInfo().areActivitiesEnabled {
            do { _ = try Activity.request(attributes:ClockAttributes(),content:content,pushType:nil) }
            catch { prefs.set("实时活动启动失败，请打开 App 刷新",forKey:"error") }
        }
    }
    static func refresh(start: Bool) async throws -> Snapshot {
        let url = address
        let data = try await fetch(url,sunday:prefs.bool(forKey:"sunday"))
        guard address == url else { throw URLError(.cancelled) }
        await update(data,start:start)
        return data
    }
}

struct TimerAction: LiveActivityIntent {
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "更新 TimeLog 计时"
    @Parameter(title:"分类") var category: String
    @Parameter(title:"原计时") var target: String
    init() {}
    init(_ category: String, _ target: String = "") {
        self.category = category
        self.target = target
    }
    func perform() async throws -> some IntentResult {
        defer { WidgetCenter.shared.reloadAllTimelines() }
        do {
            if category != "refresh" {
                guard let url = URL(string:LinkServer.address+"api/v1/shortcut"),url.scheme=="https" else { throw URLError(.badURL) }
                var req = URLRequest(url:url,timeoutInterval:6)
                req.httpMethod = "POST"
                req.setValue("application/json",forHTTPHeaderField:"Content-Type")
                req.setValue("shortcut",forHTTPHeaderField:"X-TimeLog-Client")
                var body: [String:Any] = ["action":category=="stop" ? "stop":"start","category":category]
                if target.isEmpty { body["target"] = NSNull() } else { body["target"] = target }
                req.httpBody = try JSONSerialization.data(withJSONObject:body)
                let (_,response) = try await URLSession.shared.data(for:req)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    _ = try await LinkServer.refresh(start:true)
                    throw URLError(.badServerResponse)
                }
            }
            _ = try await LinkServer.refresh(start:true)
        } catch {
            LinkServer.prefs.set("未确认更改，请刷新",forKey:"error")
            throw error
        }
        return .result()
    }
}
