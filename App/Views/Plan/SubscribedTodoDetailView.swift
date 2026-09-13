import SwiftUI
import SwiftData

/// Detail sheet for one subscribed calendar event. Ordinary feeds remain
/// read-only; Notion rows can edit title and date and write those changes back.
struct SubscribedTodoDetailView: View {
    @Bindable var todo: SubscribedTodo
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var entries: [TimeEntry]
    @Query private var allSubscribedTodos: [SubscribedTodo]
    @State private var confirmingNotionDeletion = false
    @State private var titleDraft = ""
    @FocusState private var titleIsFocused: Bool

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if todo.remotePageID.isEmpty {
                        Text(todo.title).font(.headline)
                    } else {
                        TextField("标题", text: $titleDraft)
                            .font(.headline)
                            .focused($titleIsFocused)
                            .submitLabel(.done)
                            .onSubmit(commitTitleIfNeeded)
                    }
                    LabeledContent("时间", value: timeText)
                    LabeledContent("日期", value: todo.date.formatted(.dateTime.year().month().day()))
                    if !todo.recurrenceID.isEmpty {
                        LabeledContent("重复日程", value: "是")
                    }
                    Toggle("显示在计划与变化", isOn: Binding(
                        get: { todo.showsInPlan },
                        set: { todo.showsInPlan = $0; persist() }
                    ))
                }

                if !todo.uid.isEmpty {
                    Section("记录统计") {
                        LabeledContent("累计", value: TimeFormatting.fmtDur(trackedMilliseconds))
                        LabeledContent("平均", value: trackedCount == 0 ? "—" : TimeFormatting.fmtDur(trackedMilliseconds / Double(trackedCount)))
                    }
                }

                if todo.remotePageID.isEmpty == false {
                    Section {
                        DatePicker("日期", selection: dateBinding, displayedComponents: .date)
                        Toggle("全天", isOn: allDayBinding)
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

                if !todo.notionDetailValues.isEmpty {
                    Section("Notion 属性") {
                        ForEach(todo.notionDetailValues) { property in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(property.name)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(property.value)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Section {
                    Picker("分类", selection: categoryBinding) {
                        Text("未分类").tag(UUID?.none)
                        ForEach(categories) { category in
                            Text(category.name).tag(Optional(category.id))
                        }
                    }
                    Toggle("已完成", isOn: Binding(
                        get: { todo.done },
                        set: { todo.setDone($0); persist(); NotionCalendarService.pushCompletion(for: todo, in: context) }
                    ))
                }

                if !todo.remotePageID.isEmpty {
                    Section {
                        Button("删除此 Notion 待办", role: .destructive) {
                            confirmingNotionDeletion = true
                        }
                    } footer: {
                        Text("会同时从 TimeLog 移除，并将 Notion 数据库中的页面移到废纸篓。")
                    }
                }
            }
            .navigationTitle("日程详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        commitTitleIfNeeded()
                        dismiss()
                    }
                }
            }
        }
        .onAppear { titleDraft = todo.title }
        .onChange(of: titleIsFocused) { _, focused in
            if !focused { commitTitleIfNeeded() }
        }
        .onDisappear { commitTitleIfNeeded() }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .confirmationDialog(
            "删除此 Notion 待办？",
            isPresented: $confirmingNotionDeletion,
            titleVisibility: .visible
        ) {
            Button("删除并移到 Notion 废纸篓", role: .destructive) {
                NotionCalendarService.deletePage(for: todo, in: context)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("此操作会从本地计划与变化移除该待办，并在 Notion 中将它移到废纸篓。")
        }
    }

    private var timeText: String {
        guard !todo.isAllDay else { return "全天" }
        return "\(clock(todo.startMin))–\(clock(todo.endMin))"
    }

    private var trackedEntries: [TimeEntry] {
        entries.filter { $0.linkedSubscribedTodoUID == todo.uid && $0.endTs != nil }
    }

    private var trackedMilliseconds: Double {
        trackedEntries.reduce(0) { partial, entry in
            partial + ((entry.endTs ?? entry.startTs).timeIntervalSince(entry.startTs) * 1000)
        }
    }

    private var trackedCount: Int { trackedEntries.count }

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

    private func commitTitleIfNeeded() {
        guard !todo.remotePageID.isEmpty, titleDraft != todo.title else { return }
        todo.title = titleDraft
        persist()
        NotionCalendarService.pushTitle(for: todo, in: context)
    }

    private var allDayBinding: Binding<Bool> {
        Binding(
            get: { todo.isAllDay },
            set: { value in
                todo.isAllDay = value
                if value {
                    todo.startMin = 0
                    todo.endMin = 24 * 60
                } else {
                    // A user who turns a cross-day all-day event into a timed
                    // entry expects it to live on the selected day only.
                    todo.endDate = Calendar.current.startOfDay(for: todo.date)
                }
                persist()
                NotionCalendarService.pushDate(for: todo, in: context)
            }
        )
    }

    private var categoryBinding: Binding<UUID?> {
        Binding(
            get: { todo.category?.id },
            set: { id in
                SubscribedTodoCategoryService.assign(
                    categories.first(where: { $0.id == id }),
                    to: todo,
                    all: allSubscribedTodos
                )
                persist()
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
