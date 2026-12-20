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

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        var url = address.trimmingCharacters(in:.whitespacesAndNewlines)
        if !url.hasSuffix("/") { url += "/" }
        do {
            let response = try await LinkServer.fetch(url,sunday:sunday)
            LinkServer.prefs.set(url,forKey:"address")
            LinkServer.prefs.set(sunday,forKey:"sunday")
            await LinkServer.update(response,start:true)
            WidgetCenter.shared.reloadAllTimelines()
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
                Section("使用方法") {
                    Text("填写网页首页的完整 HTTPS 地址。连接后，长按桌面添加 TimeLog Link 小组件。点击分类切换计时，点击背景进入网页。").font(.callout)
                    Text("请保持私网可用。打开 App 可同步其他设备的更改并恢复实时活动。").font(.callout)
                }
            }.navigationTitle("TimeLog Link").tint(.teal)
        }
        .onOpenURL { url in
            if let view = url.host, ["home","overlay","goals"].contains(view) { openView(view) }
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
        if !LinkServer.address.isEmpty, let url = LinkServer.web(view) { open(url) }
    }
}
