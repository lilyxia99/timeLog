import AppIntents
import SwiftUI
import WidgetKit

@main struct Phone: App {
    var body: some Scene { WindowGroup { Connection() } }
}

struct Connection: View {
    @Environment(\.scenePhase) var phase
    @Environment(\.openURL) var open
    @State var address = LinkServer.address
    @State var sunday = LinkServer.prefs.bool(forKey:"sunday")
    @State var data = LinkServer.cache
    @State var status = ""
    @State var busy = false
    @State var connected = LinkServer.address
    @State var favorite = LinkServer.prefs.string(forKey:"favorite") ?? ""
    @State var pendingFavorite: String?
    @State private var pendingView: String?
    @State private var launchError: String?

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var url = address.trimmingCharacters(in:.whitespacesAndNewlines)
        if !url.hasSuffix("/") { url += "/" }
        do {
            let response = try await LinkServer.fetch(url,sunday:sunday)
            let choice = pendingFavorite ?? favorite
            favorite = response.categories.first(where: { $0.id == choice })?.id ?? response.categories.first?.id ?? ""
            pendingFavorite = nil
            LinkServer.prefs.set(favorite,forKey:"favorite")
            LinkServer.prefs.set(url,forKey:"address")
            LinkServer.prefs.set(sunday,forKey:"sunday")
            await LinkServer.update(response,start:true)
            WidgetCenter.shared.reloadAllTimelines()
            LinkShortcuts.updateAppShortcutParameters()
            data = response
            connected = url
            address = url
            status = LinkServer.prefs.string(forKey:"error") ?? "已连接"
        } catch { status = "连接失败，请检查私网及 HTTPS 地址。"+error.localizedDescription }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section("当前计时") {
                    if let t = data?.running {
                        HStack {
                            Circle().fill(data?.color(t.category) ?? .gray).frame(width:12)
                            Text(t.name)
                            Spacer()
                            Text(t.start,style:.timer).monospacedDigit().multilineTextAlignment(.trailing)
                        }
                    } else { Text(data == nil ? "请先连接服务器":"尚未计时") }
                    if data != nil {
                        Button("打开 TimeLog 首页"){ openView("home") }
                        Button("计划与变化"){ openView("overlay") }
                        Button("一个小目标"){ openView("goals") }
                    }
                }
                Section("私网服务器") {
                    TextField("https://…/timelog-next/",text:$address)
                        .textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
                    Picker("每周第一天",selection:$sunday) {
                        Text("周一").tag(false)
                        Text("周日").tag(true)
                    }
                    Button(busy ? "正在连接…":"连接并刷新"){ Task { await refresh() } }.disabled(busy)
                    Text(status).font(.footnote)
                }
                Section("系统快捷指令") {
                    if let data {
                        Picker("常用计时",selection:$favorite) {
                            ForEach(data.categories) { cat in Text(cat.name).tag(cat.id) }
                        }.onChange(of:favorite) { _, value in
                            LinkServer.prefs.set(value,forKey:"favorite")
                        }
                    }
                    ShortcutsLink()
                    Text("在快捷指令中选择 TimeLog Link。可直接运行「开始或切换计时」或「停止计时」，也可以新建指令并指定常用分类。").font(.footnote)
                }
                Section("使用方法") {
                    Text("填写网页首页的完整 HTTPS 地址。连接后，长按桌面添加 TimeLog Link 小组件。点击分类切换计时，点击背景进入网页。").font(.callout)
                    Text("请保持私网可用。打开 App 可同步其他设备的更改并恢复实时活动。").font(.callout)
                }
            }.navigationTitle("TimeLog Link").tint(.teal)
        }
        .onChange(of:phase) { _, value in
            if value == .active, let view = pendingView { openView(view) }
        }
        .alert("无法打开网页", isPresented:Binding(get:{ launchError != nil },set:{ if !$0 { launchError = nil } })) {
            Button("好") { launchError = nil }
        } message: { Text(launchError ?? "") }
        .onOpenURL { url in
            if url.scheme == "timeloglink", url.host == "setup",
               let site = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems?.first(where:{$0.name == "site"})?.value,
               let base = URL(string:site), base.scheme == "https", base.host != nil, base.user == nil, base.password == nil {
                let items = URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
                pendingFavorite = items?.first(where:{$0.name=="category"})?.value
                sunday = items?.first(where:{$0.name=="sunday"})?.value == "true"
                address = site
                status = "请核对网址，再点连接并刷新"
                return
            }
            if url.scheme == "timeloglink", let view = url.host, ["home","overlay","goals"].contains(view) { openView(view) }
        }
        .task(id:phase == .active ? connected : "") {
            guard phase == .active, !connected.isEmpty,
                  let url = URL(string: "wss"+connected.dropFirst(5)+"api/v1/events") else { return }
            while !Task.isCancelled {
                var request = URLRequest(url:url)
                request.setValue("widget",forHTTPHeaderField:"X-TimeLog-Client")
                let socket = URLSession.shared.webSocketTask(with:request)
                socket.resume()
                do {
                    try await withTaskCancellationHandler {
                        var first = true
                        while !Task.isCancelled {
                            guard case let .string(text) = try await socket.receive() else { continue }
                            let event = try JSONDecoder().decode([String:Int].self,from:Data(text.utf8))
                            if first || event["version"] != data?.version {
                                let latest = try await LinkServer.refresh(start:true)
                                LinkShortcuts.updateAppShortcutParameters()
                                data = latest
                                status = LinkServer.prefs.string(forKey:"error") ?? "已连接"
                                WidgetCenter.shared.reloadAllTimelines()
                            }
                            first = false
                        }
                    } onCancel: { socket.cancel(with:.goingAway,reason:nil) }
                } catch {
                    socket.cancel(with:.goingAway,reason:nil)
                    if !Task.isCancelled { status = "连接中断，正在重连"; try? await Task.sleep(for:.seconds(10)) }
                }
            }
        }
    }
    func openView(_ view:String) {
        // Widget deep links may arrive before this scene becomes active.
        guard phase == .active else { pendingView = view; return }
        pendingView = nil
        guard let url = LinkServer.web(view) else {
            launchError = "请先填写 TimeLog 网页地址，点连接并刷新。"
            return
        }
        open(url) { accepted in
            if !accepted { launchError = "请检查网页地址和浏览器设置后重试。" }
        }
    }
}

struct TimerCategory: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "时间分类"
    static var defaultQuery = CategoryQuery()
    let id: String
    let name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title:"\(name)") }
}
struct CategoryQuery: EntityQuery {
    func suggestedEntities() async throws -> [TimerCategory] {
        (LinkServer.cache?.categories ?? []).map { TimerCategory(id:$0.id,name:$0.name) }
    }
    func entities(for identifiers:[String]) async throws -> [TimerCategory] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }
}

struct StartTracking: LiveActivityIntent {
    static let title: LocalizedStringResource = "开始或切换计时"
    @Parameter(title:"分类", requestValueDialog:"要记录哪个时间分类？") var category: TimerCategory
    static var parameterSummary: some ParameterSummary { Summary("开始记录 \(\.$category)") }
    func perform() async throws -> some IntentResult {
        let data = try await LinkServer.refresh(start:false)
        _ = try await TimerAction(category.id,data.running?.id ?? "").perform()
        return .result()
    }
}
struct StopTracking: LiveActivityIntent {
    static let title: LocalizedStringResource = "停止计时"
    func perform() async throws -> some IntentResult {
        let data = try await LinkServer.refresh(start:false)
        if let timer = data.running {
            _ = try await TimerAction("stop",timer.id).perform()
        } else { WidgetCenter.shared.reloadAllTimelines() }
        return .result()
    }
}
struct FavoriteTracking: LiveActivityIntent {
    static let title: LocalizedStringResource = "常用计时"
    func perform() async throws -> some IntentResult {
        let data = try await LinkServer.refresh(start:false)
        guard let id = LinkServer.prefs.string(forKey:"favorite"), data.categories.contains(where:{$0.id==id}) else {
            throw NSError(domain:"TimeLog",code:1,userInfo:[NSLocalizedDescriptionKey:"请先打开 TimeLog Link 选择常用分类"])
        }
        _ = try await TimerAction(id,data.running?.id ?? "").perform()
        return .result()
    }
}
struct LinkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent:FavoriteTracking(),phrases:["用 \(.applicationName) 开始常用计时"],
                    shortTitle:"常用计时",systemImageName:"star.circle")
        AppShortcut(intent:StartTracking(), phrases:["用 \(.applicationName) 开始计时","用\(.applicationName)记录\(\.$category)"],
                    shortTitle:"开始或切换计时",systemImageName:"play.circle")
        AppShortcut(intent:StopTracking(),phrases:["用 \(.applicationName) 停止计时"],
                    shortTitle:"停止计时",systemImageName:"stop.circle")
    }
}
