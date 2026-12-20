import SwiftUI
import AppIntents
import ActivityKit
import WidgetKit

struct Category: Codable, Identifiable, Hashable {
    let id, name, colorHex: String
    var ink: Color {
        let n = Int(colorHex.dropFirst(),radix:16) ?? 0
        let channels = [16,8,0].map { Double(n >> $0 & 255)/255 }
        let linear = channels.map { $0 <= 0.04045 ? $0/12.92 : pow(($0+0.055)/1.055,2.4) }
        return linear[0]*0.2126 + linear[1]*0.7152 + linear[2]*0.0722 > 0.179 ? .black : .white
    }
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
        var active: Category?
        var choices: [Category]?
        var page: Int?
        var pages: Int?
        var loading: String?
        var failed: Bool?
        mutating func show(_ categories:[Category],page index:Int) {
            let size = 12
            let count = max(1,(categories.count+size-1)/size)
            let offset = max(0,index) % count
            choices = Array(categories.dropFirst(offset*size).prefix(size))
            page = offset
            pages = count
        }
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
        guard var site = URLComponents(string:address), site.scheme == "https",
              site.host != nil, site.user == nil, site.password == nil else { return nil }
        if !site.path.hasSuffix("/") { site.path += "/" }
        site.queryItems = [URLQueryItem(name:"view",value:view)]
        site.fragment = nil
        return site.url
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
        var state = ClockAttributes.ContentState(id:timer.id,name:timer.name,start:timer.start)
        state.active = data.categories.first { $0.id == timer.category }
        let index = data.categories.firstIndex { $0.id == timer.category } ?? 0
        state.show(data.categories,page:index/12)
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
        if category.hasPrefix("page-") {
            let key = String(category.dropFirst(5))
            if key == "live" {
                for activity in Activity<ClockAttributes>.activities {
                    var state = activity.content.state
                    guard state.id == target, let data = LinkServer.cache else { continue }
                    state.show(data.categories,page:(state.page ?? 0)+1)
                    await activity.update(ActivityContent(state:state,staleDate:activity.content.staleDate))
                }
            } else if let index = Int(target), ["medium","large"].contains(key) {
                LinkServer.prefs.set(index,forKey:key)
                WidgetCenter.shared.reloadTimelines(ofKind:"Link.home")
            }
            return .result()
        }
        defer { WidgetCenter.shared.reloadAllTimelines() }
        await feedback(failed:false)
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
            await feedback(failed:true)
            LinkServer.prefs.set("未确认更改，请刷新",forKey:"error")
            throw error
        }
        return .result()
    }

    private func feedback(failed:Bool) async {
        for activity in Activity<ClockAttributes>.activities {
            var state = activity.content.state
            guard category == "refresh" || state.id == target else { continue }
            state.loading = failed ? nil : category
            state.failed = failed
            await activity.update(ActivityContent(state:state,staleDate:activity.content.staleDate))
        }
    }
}
