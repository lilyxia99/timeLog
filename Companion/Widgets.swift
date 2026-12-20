import SwiftUI
import WidgetKit
import ActivityKit

struct Entry: TimelineEntry {
    var date = Date()
    var data = LinkServer.cache
    var error = LinkServer.prefs.string(forKey:"error")
}
struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry() }
    func getSnapshot(in context: Context, completion: @escaping (Entry)->Void) { completion(Entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>)->Void) {
        Task {
            var entry = Entry()
            let last = LinkServer.prefs.object(forKey:"updated") as? Date ?? .distantPast
            if !LinkServer.address.isEmpty && Date().timeIntervalSince(last)>60 {
                do {
                    entry.data = try await LinkServer.refresh(start:false)
                    entry.error = nil
                } catch { entry.error = "离线 · 显示上次同步" }
            }
            completion(Timeline(entries:[entry],policy:.after(Date().addingTimeInterval(900))))
        }
    }
}
struct Dashboard: View {
    @Environment(\.widgetFamily) var family
    let entry: Entry
    let view: String
    let title: String

    var body: some View {
        VStack(alignment:.leading,spacing:6) {
            if let data = entry.data {
                HStack {
                    if view == "home", let t = data.running {
                        Circle().fill(data.color(t.category)).frame(width:9)
                        Text(t.name).bold().lineLimit(1)
                        Text(t.start,style:.timer).monospacedDigit()
                        Button(intent:TimerAction("stop",t.id)){Image(systemName:"stop.fill")}.accessibilityLabel("停止")
                    } else { Text(title).bold(); Spacer() }
                    Button(intent:TimerAction("refresh")){ Image(systemName:"arrow.clockwise") }.accessibilityLabel("刷新")
                }.font(.subheadline).buttonStyle(.plain)
                if let message = entry.error { Text(message).font(.caption2).foregroundStyle(.orange) }
                if view == "home" {
                    let columns = family == .systemLarge ? 3 : 5
                    LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:4),count:columns),spacing:4) {
                        ForEach(data.categories.prefix(family == .systemLarge ? 18 : 10)) { cat in
                            Button(intent:TimerAction(cat.id,data.running?.id ?? "")) {
                                Text(cat.name).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.65)
                                    .frame(maxWidth:.infinity,minHeight:family == .systemLarge ? 33:27)
                                    .foregroundStyle(.white).background(cat.color.overlay(.black.opacity(0.28))).clipShape(RoundedRectangle(cornerRadius:6))
                                    .overlay(RoundedRectangle(cornerRadius:6).stroke(.primary.opacity(data.running?.category == cat.id ? 1:0),lineWidth:2))
                            }.buttonStyle(.plain)
                        }
                    }
                } else if view == "overlay" {
                    HStack { Text("计划").frame(maxWidth:.infinity); Text("实际").frame(maxWidth:.infinity) }.font(.caption)
                    HStack(spacing:4) {
                        graph(data,true)
                        VStack { Text("0"); Spacer(); Text("12"); Spacer(); Text("24") }.font(.caption2).foregroundStyle(.secondary)
                        graph(data,false)
                    }
                } else {
                    let bit = 1 << ((Calendar.current.component(.weekday,from:entry.date)+5)%7)
                    let goals = data.progress.filter { $0.mask & bit != 0 }
                    if goals.isEmpty { Text("今天没有安排目标").foregroundStyle(.secondary) }
                    ForEach(Array(goals.prefix(family == .systemLarge ? 7:3).enumerated()),id:\.offset) { _,g in
                        VStack(spacing:2) {
                            HStack {
                                Text(g.name).lineLimit(1)
                                Spacer()
                                Text((g.maximum ? "上限 ":"")+"\(Int(g.value))/\(Int(g.amount))"+(g.count ? " 次":" 分钟"))
                            }.font(.caption)
                            ProgressView(value:min(1,g.value/g.amount)).tint(data.color(g.category))
                        }
                    }
                }
            } else { Text("打开 TimeLog Link 连接服务器") }
        }.containerBackground(.background,for:.widget).widgetURL(LinkServer.route(view))
    }

    func graph(_ data: Snapshot,_ plan: Bool) -> some View {
        Canvas { ctx,size in
            let hours = max(1,ceil((data.until-data.day)/3600000))
            let h = size.height/hours
            for i in 0..<Int(hours) {
                let rect = CGRect(x:0,y:CGFloat(i)*h,width:size.width,height:max(1,h-0.7))
                ctx.fill(Path(rect),with:.color(.gray.opacity(0.13)))
                for b in data.blocks where b.planned == plan {
                    let slot = data.day+Double(i)*3600000
                    let a = max(slot,b.start), z = min(slot+3600000,b.end)
                    if z>a {
                        let r = CGRect(x:(a-slot)/3600000*size.width,y:rect.minY,width:max(1,(z-a)/3600000*size.width),height:rect.height)
                        ctx.fill(Path(r),with:.color(data.color(b.category).opacity(b.done ? 0.45:1)))
                    }
                }
            }
        }
    }
}

func panel(_ view:String,_ title:String) -> some WidgetConfiguration {
        StaticConfiguration(kind:"Link."+view,provider:Provider()) { entry in
            Dashboard(entry:entry,view:view,title:title)
        }.configurationDisplayName(title).description("点击背景打开对应的 TimeLog 页面").supportedFamilies([.systemMedium,.systemLarge])
}
struct HomeWidget: Widget { var body: some WidgetConfiguration { panel("home","计时与分类") } }
struct PlanWidget: Widget { var body: some WidgetConfiguration { panel("overlay","计划与变化") } }
struct GoalsWidget: Widget { var body: some WidgetConfiguration { panel("goals","一个小目标") } }
struct LockClock: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"Link.lock",provider:Provider()) { entry in
            HStack {
                VStack(alignment:.leading) {
                    if let timer = entry.data?.running {
                        Text(timer.name).font(.caption).lineLimit(1)
                        Text(timer.start,style:.timer).monospacedDigit().bold()
                    } else { Text("尚未计时") }
                }
                Button(intent:TimerAction("refresh")) { Image(systemName:"arrow.clockwise") }
            }.containerBackground(.clear,for:.widget).widgetURL(LinkServer.route("home"))
        }.configurationDisplayName("锁屏计时").supportedFamilies([.accessoryRectangular])
    }
}
struct LiveClock: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for:ClockAttributes.self) { context in
            HStack {
                Image(systemName:"timer").foregroundStyle(.mint)
                Text(context.state.name).bold()
                Text(context.state.start,style:.timer).monospacedDigit()
                if context.isStale { Image(systemName:"clock.badge.exclamationmark") }
                Button(intent:TimerAction("refresh")) { Image(systemName:"arrow.clockwise") }
                Button(intent:TimerAction("stop",context.state.id)) { Image(systemName:"stop.fill") }
            }.padding().widgetURL(LinkServer.route("home"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { Text(context.state.name).bold() }
                DynamicIslandExpandedRegion(.trailing) { Text(context.state.start,style:.timer).monospacedDigit().frame(width:100) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        Button(intent:TimerAction("refresh")) { Label("刷新",systemImage:"arrow.clockwise") }
                        Button(intent:TimerAction("stop",context.state.id)) { Label("停止",systemImage:"stop.fill") }
                    }
                }
            } compactLeading: { Text(String(context.state.name.prefix(2))).foregroundStyle(.mint) }
              compactTrailing: { Text(context.state.start,style:.timer).monospacedDigit().frame(width:66).font(.caption) }
              minimal: { Image(systemName:"timer") }
              .widgetURL(LinkServer.route("home"))
        }
    }
}
@main struct Widgets: WidgetBundle {
    var body: some Widget {
        HomeWidget()
        PlanWidget()
        GoalsWidget()
        LockClock()
        LiveClock()
    }
}
