import SwiftUI
import SwiftData

/// Read-only page for one subscribed calendar event.
///
/// The feed owns everything shown here except `done` and `showsInPlan`, so the
/// page never offers to edit the title or the times — it exists to make the
/// detail the feed already carries reachable: a meeting link you can tap, an
/// address you can open in Maps.
struct SubscribedTodoDetailView: View {
    @Bindable var todo: SubscribedTodo
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(todo.title)
                        .font(.headline)
                    LabeledContent("时间", value: timeText)
                    LabeledContent("日期", value: todo.date.formatted(.dateTime.year().month().day()))
                }

                if todo.remotePageID.isEmpty == false {
                    Section {
                        DatePicker("日期", selection: dateBinding, displayedComponents: .date)
                        if !todo.isAllDay {
                            DatePicker("开始", selection: startTimeBinding, displayedComponents: .hourAndMinute)
                            DatePicker("结束", selection: endTimeBinding, displayedComponents: .hourAndMinute)
                        }
                    } header: {
                        Text("修改 Notion 时间")
                    } footer: {
                        Text("改动会先显示在本机，并在后台写回 Notion。")
                    }
                }

                if !todo.location.isEmpty {
                    Section("地点") {
                        // Opening Maps rather than linkifying the text: a
                        // calendar address is rarely a tappable URL.
                        Button {
                            openInMaps(todo.location)
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "mappin.and.ellipse")
                                Text(todo.location)
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 0)
                                Image(systemName: "arrow.up.forward.app")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let link = URL(string: todo.url), !todo.url.isEmpty {
                    Section("链接") {
                        Link(destination: link) {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "link")
                                Text(todo.url)
                                    .multilineTextAlignment(.leading)
                                    .lineLimit(3)
                            }
                        }
                    }
                }

                if !todo.notes.isEmpty {
                    Section("说明") {
                        // Detected links inside the description stay tappable.
                        Text(attributed(todo.notes))
                            .textSelection(.enabled)
                    }
                }

                Section {
                    Toggle("已完成", isOn: Binding(
                        get: { todo.done },
                        set: { todo.setDone($0); persist(); NotionCalendarService.pushCompletion(for: todo, in: context) }
                    ))
                    Toggle("显示在计划与变化", isOn: Binding(
                        get: { todo.showsInPlan },
                        set: { todo.showsInPlan = $0; persist() }
                    ))
                } footer: {
                    Text("标题和时间由订阅日历提供，无法在这里修改。")
                }
            }
            .navigationTitle("日程详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private var timeText: String {
        guard !todo.isAllDay else { return "全天" }
        return "\(clock(todo.startMin))–\(clock(todo.endMin))"
    }

    private func clock(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let matches = detector?.matches(
            in: text, range: NSRange(text.startIndex..., in: text)
        ) ?? []
        for match in matches {
            guard let url = match.url,
                  let range = Range(match.range, in: text),
                  let target = result.range(of: String(text[range]))
            else { continue }
            result[target].link = url
        }
        return result
    }

    private func openInMaps(_ address: String) {
        let query = address.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? address
        guard let url = URL(string: "http://maps.apple.com/?q=\(query)") else { return }
        UIApplication.shared.open(url)
    }

    private func persist() {
        WidgetRefresher.saveAndSyncWidgets(context)
        AppGroup.markDataChanged()
    }

    private var dateBinding: Binding<Date> {
        Binding(
            get: { todo.date },
            set: { value in
                todo.date = Calendar.current.startOfDay(for: value)
                todo.dayKey = PlanCompletion.dayKey(for: value)
                persist()
                NotionCalendarService.pushDate(for: todo, in: context)
            }
        )
    }

    private var startTimeBinding: Binding<Date> {
        Binding(
            get: { date(for: todo.startMin) },
            set: { value in
                todo.startMin = minute(of: value)
                todo.endMin = max(todo.startMin + 1, todo.endMin)
                persist()
                NotionCalendarService.pushDate(for: todo, in: context)
            }
        )
    }

    private var endTimeBinding: Binding<Date> {
        Binding(
            get: { date(for: todo.endMin) },
            set: { value in
                todo.endMin = max(todo.startMin + 1, minute(of: value))
                persist()
                NotionCalendarService.pushDate(for: todo, in: context)
            }
        )
    }

    private func date(for minute: Int) -> Date {
        Calendar.current.date(byAdding: .minute, value: minute, to: todo.date) ?? todo.date
    }

    private func minute(of date: Date) -> Int {
        let values = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (values.hour ?? 0) * 60 + (values.minute ?? 0)
    }
}
