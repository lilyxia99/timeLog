import SwiftUI
import WidgetKit
import ActivityKit

struct Entry: TimelineEntry {
    var date = Date()
    var data = LinkServer.cache
    var error = LinkServer.prefs.string(forKey:"error")
    var mediumPage = LinkServer.prefs.integer(forKey:"medium")
    var largePage = LinkServer.prefs.integer(forKey:"large")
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
                let large = family == .systemLarge
                let limit = large ? 24 : 12
                let count = max(1,(data.categories.count+limit-1)/limit)
                let index = (large ? entry.largePage : entry.mediumPage) % count
                HStack(spacing:7) {
                    if view == "home", let t = data.running {
                        Circle().fill(data.color(t.category)).frame(width:9)
                        Text(t.name).bold().lineLimit(1).minimumScaleFactor(0.65).layoutPriority(1)
                        Text(t.start,style:.timer).monospacedDigit().frame(width:75,alignment:.leading)
                        Spacer(minLength:0)
                        Button(intent:TimerAction("stop",t.id)){Image(systemName:"stop.fill")}.accessibilityLabel("停止")
                    } else { Text(title).bold(); Spacer() }
                    if view == "home" && count > 1 {
                        Button(intent:TimerAction(large ? "page-large":"page-medium",String((index+1)%count))){
                            Text("\(index+1)/\(count) ›").font(.caption.bold())
                        }.accessibilityLabel("下一页分类")
                    }
                    Button(intent:TimerAction("refresh")){ Image(systemName:"arrow.clockwise") }.accessibilityLabel("刷新")
                }.font(.subheadline).buttonStyle(.plain)
                if let message = entry.error { Text(message).font(.caption2).foregroundStyle(.orange) }
                if view == "home" {
                    Palette(categories:Array(data.categories.dropFirst(index*limit).prefix(limit)),
                            timerID:data.running?.id ?? "",selected:data.running?.category)
                        .invalidatableContent()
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
                        Text(timer.name).font(.caption).lineLimit(1).minimumScaleFactor(0.65).foregroundStyle(entry.data?.color(timer.category) ?? .primary)
                        Text(timer.start,style:.timer).monospacedDigit().bold()
                    } else { Text("尚未计时") }
                }
                Button(intent:TimerAction("refresh")) { Image(systemName:"arrow.clockwise") }
            }.containerBackground(.clear,for:.widget).widgetURL(LinkServer.route("home"))
        }.configurationDisplayName("锁屏计时").supportedFamilies([.accessoryRectangular])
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

struct Palette: View {
    let categories: [Category]
    let timerID: String
    let selected: String?
    var loading: String? = nil
    var body: some View {
        let rows = (categories.count+3)/4
        VStack(spacing:3) {
            ForEach(0..<rows,id:\.self) { row in
                HStack(spacing:4) {
                    ForEach(Array(categories.dropFirst(row*4).prefix(4))) { c in
                        Button(intent:TimerAction(c.id,timerID)) {
                            HStack(spacing:2) {
                                if loading == c.id {
                                    Image(systemName:"ellipsis").symbolEffect(.pulse,value:loading)
                                } else if c.id == selected { Image(systemName:"checkmark").font(.system(size:9,weight:.bold)) }
                                Text(c.name).lineLimit(1).minimumScaleFactor(0.62)
                            }
                            .font(.system(size:12,weight:.semibold))
                            .padding(.horizontal,2)
                            .frame(maxWidth:.infinity,maxHeight:.infinity)
                            .foregroundStyle(c.ink).background(c.color,in:RoundedRectangle(cornerRadius:6))
                        }.buttonStyle(.plain).accessibilityLabel(c.name)
                        .disabled(loading != nil || selected == c.id)
                    }
                }
            }
        }
    }
}

private typealias ClockState = ClockAttributes.ContentState
private extension ClockAttributes.ContentState {
    var tint: Color { active?.color ?? .mint }
    var pending: String? {
        guard let loading else { return nil }
        if loading == "refresh" { return "刷新中" }
        if loading == "stop" { return "停止中" }
        return "切换至 " + (choices?.first { $0.id == loading }?.name ?? "新分类")
    }
}

private struct LiveLabel: View {
    let state: ClockState
    var compact = false
    var body: some View {
        HStack(spacing:3) {
            if state.loading != nil {
                Image(systemName:"ellipsis").symbolEffect(.pulse,value:state.loading)
            }
            Text(state.failed == true ? "请刷新" : (compact ? state.name : state.pending ?? state.name))
                .lineLimit(compact ? 1 : 2).minimumScaleFactor(0.56)
        }
        .font(.system(size:compact ? 13:15,weight:.bold))
        .padding(.horizontal,compact ? 4:7).padding(.vertical,3)
        .foregroundStyle(state.active?.ink ?? .black)
        .background(state.tint,in:RoundedRectangle(cornerRadius:7))
        .animation(.easeInOut(duration:0.35),value:state.loading)
        .accessibilityLabel(state.pending ?? state.name)
    }
}

private struct LiveControls: View {
    let state: ClockState
    let stale: Bool
    var island = false
    var body: some View {
        VStack(spacing:5) {
            HStack {
                if !island { LiveLabel(state:state) }
                actions
            }
            palette
        }
    }
    var actions: some View {
        HStack(spacing:8) {
            if !island { Text(state.start,style:.timer).monospacedDigit().bold().frame(width:88) }
            Spacer(minLength:0)
            if (state.pages ?? 1)>1 {
                Button(intent:TimerAction("page-live",state.id)) {
                    Text("\((state.page ?? 0)+1)/\(state.pages ?? 1) ›").font(.caption)
                }
            }
            Button(intent:TimerAction("refresh")) {
                Image(systemName:stale ? "exclamationmark.arrow.circlepath":"arrow.clockwise").frame(width:26,height:28)
            }.accessibilityLabel("刷新")
            Button(intent:TimerAction("stop",state.id)) {
                Image(systemName:"stop.circle.fill").font(.title3).frame(width:26,height:28)
            }.accessibilityLabel("停止计时")
        }.buttonStyle(.plain).disabled(state.loading != nil)
    }
    @ViewBuilder var palette: some View {
        if let cats = state.choices, !cats.isEmpty {
            Palette(categories:cats,timerID:state.id,selected:state.active?.id,loading:state.loading)
                .frame(height:CGFloat((cats.count+3)/4)*28)
        }
    }
}
struct LiveClock: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for:ClockAttributes.self) { context in
            LiveControls(state:context.state,stale:context.isStale)
                .padding(.horizontal,14).padding(.vertical,10)
                .activityBackgroundTint(context.state.tint.opacity(0.18))
                .widgetURL(LinkServer.route("home"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveLabel(state:context.state).frame(maxWidth:105)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.start,style:.timer).monospacedDigit().bold().frame(width:92)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveControls(state:context.state,stale:context.isStale,island:true)
                }
            } compactLeading: {
                LiveLabel(state:context.state,compact:true).frame(maxWidth:64)
            } compactTrailing: {
                Text(context.state.start,style:.timer).monospacedDigit().frame(width:63).font(.caption)
            } minimal: {
                Image(systemName:"timer").foregroundStyle(context.state.tint)
            }
            .keylineTint(context.state.tint)
            .widgetURL(LinkServer.route("home"))
        }
    }
}
