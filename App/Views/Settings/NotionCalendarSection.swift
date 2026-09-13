import SwiftUI
import SwiftData

/// Settings flow for a Notion database calendar. The schema is always read
/// from Notion before configuration, so users never have to type fragile
/// property names by hand.
struct NotionCalendarSection: View {
    @Environment(\.modelContext) private var context
    @Query private var subscriptions: [CalendarSubscription]
    @Query private var todos: [SubscribedTodo]

    @State private var showingSetup = false
    @State private var editingSubscription: CalendarSubscription?
    @State private var tokenSubscription: CalendarSubscription?
    @State private var syncing = false

    private var notionSubscriptions: [CalendarSubscription] {
        subscriptions.filter { $0.source == NotionCalendarService.source }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Notion 数据库", systemImage: "n.square")
                    .font(.headline)
                Spacer()
                Button("添加") { editingSubscription = nil; showingSetup = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if !notionSubscriptions.isEmpty {
                    Button("刷新") { syncAll() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(syncing)
                }
            }

            ForEach(notionSubscriptions) { subscription in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Toggle(subscription.title, isOn: Binding(
                            get: { subscription.enabled },
                            set: { subscription.enabled = $0; try? context.save() }
                        ))
                        Button { sync(subscription) } label: { Image(systemName: "arrow.clockwise") }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(syncing)
                        Button { tokenSubscription = subscription } label: { Image(systemName: "key.fill") }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityLabel("管理 Notion Token")
                        Button { editingSubscription = subscription; showingSetup = true } label: { Image(systemName: "slider.horizontal.3") }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .accessibilityLabel("编辑字段与筛选")
                        Button(role: .destructive) { remove(subscription) } label: { Image(systemName: "trash") }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    let count = todos.filter { $0.subscriptionID == subscription.id }.count
                    Text("\(count) 个待办" + statusText(subscription))
                        .font(.caption2)
                        .foregroundStyle(subscription.lastError == nil ? Color.secondary : Color.red)
                }
                .padding(.vertical, 3)
            }

            Text("连接后会读取数据库 property，由你选择标题、日期、完成状态和显示筛选。完成勾选会后台写回 Notion；普通刷新不会阻塞操作。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $showingSetup) {
            NotionCalendarSetupView(subscription: editingSubscription) { subscription, isNew in
                if isNew { context.insert(subscription) }
                try? context.save()
                showingSetup = false
                sync(subscription)
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $tokenSubscription) { subscription in
            NotionTokenEditor(subscriptionID: subscription.id) { sync(subscription) }
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
    }

    private func statusText(_ subscription: CalendarSubscription) -> String {
        if let error = subscription.lastError { return " · \(error)" }
        if let date = subscription.lastFetched { return " · 更新于 \(date.formatted(date: .abbreviated, time: .shortened))" }
        return ""
    }

    private func sync(_ subscription: CalendarSubscription) {
        syncing = true
        Task { @MainActor in
            await NotionCalendarService.sync(subscription, in: context)
            syncing = false
        }
    }

    private func syncAll() {
        syncing = true
        Task { @MainActor in
            for subscription in notionSubscriptions where subscription.enabled {
                await NotionCalendarService.sync(subscription, in: context)
            }
            syncing = false
        }
    }

    private func remove(_ subscription: CalendarSubscription) {
        for todo in todos where todo.subscriptionID == subscription.id { context.delete(todo) }
        NotionCalendarService.deleteToken(subscriptionID: subscription.id)
        context.delete(subscription)
        try? context.save()
        AppGroup.markDataChanged()
    }
}

private struct NotionCalendarSetupView: View {
    @Environment(\.dismiss) private var dismiss
    let subscription: CalendarSubscription?
    let onSave: (CalendarSubscription, Bool) -> Void

    @State private var token = ""
    @State private var database = ""
    @State private var schema: NotionCalendarService.Schema?
    @State private var titleID = ""
    @State private var dateID = ""
    @State private var completionID = ""
    @State private var completedStatusID = ""
    @State private var actualDurationID = ""
    @State private var detailPropertyIDs: Set<String> = []
    @State private var filters: [NotionFilterDraft] = []
    @State private var loading = false
    @State private var error: String?

    private var titleProperties: [NotionCalendarService.Property] { schema?.properties.filter { $0.kind == "title" } ?? [] }
    private var dateProperties: [NotionCalendarService.Property] { schema?.properties.filter { $0.kind == "date" } ?? [] }
    private var completionProperties: [NotionCalendarService.Property] { schema?.properties.filter { $0.kind == "checkbox" || $0.kind == "status" } ?? [] }
    private var durationProperties: [NotionCalendarService.Property] { schema?.properties.filter { $0.kind == "number" } ?? [] }
    private var filterProperties: [NotionCalendarService.Property] { schema?.properties.filter { ["checkbox", "status", "select"].contains($0.kind) } ?? [] }
    private var selectedCompletion: NotionCalendarService.Property? { schema?.properties.first { $0.id == completionID } }
    private var isNew: Bool { subscription == nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("1. 连接 Notion") {
                    if isNew {
                        SecureField("Internal Integration Token", text: $token)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        Text("授权 Token 请从上一页的钥匙按钮单独管理。这里仅修改数据库、显示字段和筛选。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    TextField("数据库链接或 ID", text: $database)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button { loadSchema() } label: {
                        if loading { ProgressView() } else { Text("读取数据库 property") }
                    }
                    .disabled(loading || (token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && subscription == nil) || database.isEmpty)
                    Text("先在 Notion 数据库的 ••• → Add connections 中添加你的 integration，并给它 Read content 与 Update content 权限。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let schema {
                    Section("2. 显示字段") {
                        Text(schema.title).font(.caption).foregroundStyle(.secondary)
                        Picker("标题", selection: $titleID) {
                            Text("请选择").tag("")
                            ForEach(titleProperties) { property in Text(property.displayName).tag(property.id) }
                        }
                        Picker("时间", selection: $dateID) {
                            Text("请选择").tag("")
                            ForEach(dateProperties) { property in Text(property.displayName).tag(property.id) }
                        }
                        Picker("完成状态", selection: $completionID) {
                            Text("不写回完成状态").tag("")
                            ForEach(completionProperties) { property in Text(property.displayName).tag(property.id) }
                        }
                        if selectedCompletion?.kind == "status" {
                            Picker("哪个状态算完成", selection: $completedStatusID) {
                                Text("请选择").tag("")
                                ForEach(selectedCompletion?.options ?? []) { option in Text(option.name).tag(option.id) }
                            }
                        }
                        Picker("实际用时回写", selection: $actualDurationID) {
                            Text("不写回实际用时").tag("")
                            ForEach(durationProperties) { property in Text(property.displayName).tag(property.id) }
                        }
                        Text("选择一个 Notion 数字 property。关联实际时间块后会写入累计实际分钟；进行中的关联记录会在结束时写入。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Section("3. 仅显示符合条件的任务（可选）") {
                        ForEach($filters) { $filter in
                            notionFilterRow($filter)
                        }
                        Button("添加筛选条件", systemImage: "plus") { filters.append(NotionFilterDraft()) }
                        Text("选中同一个 property 的多个值（例如「待办」和「doge」）会按“任一符合”显示。不同 property 之间则同时满足。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Section("4. 详情额外显示的 property（可选）") {
                        ForEach(schema.properties) { property in
                            Toggle(property.displayName, isOn: Binding(
                                get: { detailPropertyIDs.contains(property.id) },
                                set: { selected in
                                    if selected { detailPropertyIDs.insert(property.id) }
                                    else { detailPropertyIDs.remove(property.id) }
                                }
                            ))
                        }
                        Text("可多选。所选 property 只在 TimeLog 的待办详情展示，不会写回 Notion。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("订阅 Notion 待办")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "添加" : "保存") { save() }
                        .disabled(schema == nil || titleID.isEmpty || dateID.isEmpty || (selectedCompletion?.kind == "status" && completedStatusID.isEmpty))
                }
            }
        }
        .onAppear {
            loadExistingValues()
            if subscription != nil { loadSchema() }
        }
    }

    private func loadSchema() {
        loading = true
        error = nil
        Task {
            do {
                let loaded: NotionCalendarService.Schema
                if token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let subscription {
                    loaded = try await NotionCalendarService.inspect(subscription)
                } else {
                    loaded = try await NotionCalendarService.inspect(databaseInput: database, token: token.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                await MainActor.run {
                    schema = loaded
                    if titleID.isEmpty { titleID = loaded.properties.first(where: { $0.kind == "title" })?.id ?? "" }
                    if dateID.isEmpty { dateID = loaded.properties.first(where: { $0.kind == "date" })?.id ?? "" }
                    // Notion query filters store select/status *names*, while
                    // the settings toggles are keyed by their stable IDs.
                    // Translate the saved names only after the schema arrives,
                    // rather than showing every old option as unselected.
                    filters = normalizedFilters(filters, for: loaded)
                    loading = false
                }
            } catch {
                await MainActor.run { self.error = error.localizedDescription; loading = false }
            }
        }
    }

    private func save() {
        guard let schema else { return }
        let target = subscription ?? CalendarSubscription(url: database, title: schema.title, source: NotionCalendarService.source)
        target.url = database
        target.title = schema.title
        target.notionDataSourceID = schema.dataSourceID
        target.notionTitlePropertyID = titleID
        target.notionDatePropertyID = dateID
        target.notionCompletionPropertyID = completionID.nilIfEmpty
        target.notionCompletionKind = selectedCompletion?.kind
        target.notionCompletedStatusID = completedStatusID.nilIfEmpty
        target.notionActualDurationPropertyID = actualDurationID.nilIfEmpty
        target.notionFilterJSON = filterJSON()
        target.notionDetailPropertyIDs = schema.properties
            .filter { detailPropertyIDs.contains($0.id) }
            .map(\.id)
        do {
            if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try NotionCalendarService.saveToken(token.trimmingCharacters(in: .whitespacesAndNewlines), subscriptionID: target.id)
            }
            onSave(target, isNew)
        } catch let caughtError { error = caughtError.localizedDescription }
    }

    private func filterJSON() -> String? {
        let clauses = filters.compactMap { filter -> Any? in
            guard let property = schema?.properties.first(where: { $0.id == filter.propertyID }), !filter.valueIDs.isEmpty else { return nil }
            let bodies: [[String: Any]] = filter.valueIDs.compactMap { valueID in
                let value: [String: Any]
                switch property.kind {
                case "checkbox": value = ["checkbox": ["equals": valueID == "true"]]
                case "status", "select":
                    let optionName = property.options.first(where: { $0.id == valueID })?.name ?? valueID
                    value = [property.kind: ["equals": optionName]]
                default: return nil
                }
                return ["property": property.id].merging(value, uniquingKeysWith: { _, new in new })
            }
            guard !bodies.isEmpty else { return nil }
            return bodies.count == 1 ? bodies[0] : ["or": bodies]
        }
        guard !clauses.isEmpty else { return nil }
        let payload: Any
        if clauses.count == 1 {
            payload = clauses[0]
        } else {
            payload = ["and": clauses] as [String: Any]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @ViewBuilder private func notionFilterRow(_ filter: Binding<NotionFilterDraft>) -> some View {
        HStack {
            Picker("Property", selection: filter.propertyID) {
                Text("请选择").tag("")
                ForEach(filterProperties) { property in Text(property.displayName).tag(property.id) }
            }
            Button(role: .destructive) { filters.removeAll { $0.id == filter.wrappedValue.id } } label: { Image(systemName: "minus.circle") }
        }
        if let property = schema?.properties.first(where: { $0.id == filter.wrappedValue.propertyID }) {
            if property.kind == "checkbox" {
                Picker("值", selection: Binding(
                    get: { filter.wrappedValue.valueIDs.first ?? "true" },
                    set: { filter.wrappedValue.valueIDs = [$0] }
                )) { Text("已勾选").tag("true"); Text("未勾选").tag("false") }
            } else {
                ForEach(property.options) { option in
                    Toggle(option.name, isOn: Binding(
                        get: { filter.wrappedValue.valueIDs.contains(option.id) },
                        set: { enabled in
                            if enabled { filter.wrappedValue.valueIDs.insert(option.id) }
                            else { filter.wrappedValue.valueIDs.remove(option.id) }
                        }
                    ))
                }
            }
        }
    }

    private func loadExistingValues() {
        guard let subscription else { return }
        database = subscription.url
        titleID = subscription.notionTitlePropertyID ?? ""
        dateID = subscription.notionDatePropertyID ?? ""
        completionID = subscription.notionCompletionPropertyID ?? ""
        completedStatusID = subscription.notionCompletedStatusID ?? ""
        actualDurationID = subscription.notionActualDurationPropertyID ?? ""
        detailPropertyIDs = Set(subscription.notionDetailPropertyIDs)
        filters = NotionFilterDraft.decode(subscription.notionFilterJSON)
    }

    private func normalizedFilters(
        _ drafts: [NotionFilterDraft], for schema: NotionCalendarService.Schema
    ) -> [NotionFilterDraft] {
        drafts.map { draft in
            guard let property = schema.properties.first(where: { $0.id == draft.propertyID }),
                  property.kind == "status" || property.kind == "select"
            else { return draft }
            let ids = Set(draft.valueIDs.map { stored in
                if property.options.contains(where: { $0.id == stored }) { return stored }
                return property.options.first(where: { $0.name == stored })?.id ?? stored
            })
            return NotionFilterDraft(propertyID: draft.propertyID, valueIDs: ids)
        }
    }
}

/// Re-authentication is deliberately a separate sheet from property editing.
/// Saving a Keychain token dismisses only this small sheet, never the existing
/// Notion subscription editor.
private struct NotionTokenEditor: View {
    @Environment(\.dismiss) private var dismiss
    let subscriptionID: UUID
    let onSaved: () -> Void
    @State private var token = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Notion 授权") {
                    SecureField("Internal Integration Token", text: $token)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("令牌会仅保存到本机钥匙串，不会显示在订阅设置或备份中。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let error { Section { Text(error).foregroundStyle(.red) } }
            }
            .navigationTitle("替换 Notion Token")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        do {
            try NotionCalendarService.saveToken(token.trimmingCharacters(in: .whitespacesAndNewlines), subscriptionID: subscriptionID)
            onSaved()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct NotionFilterDraft: Identifiable, Equatable {
    let id = UUID()
    var propertyID = ""
    var valueIDs: Set<String> = []
    static func decode(_ raw: String?) -> [NotionFilterDraft] {
        guard let raw, let data = raw.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) else { return [] }
        func leaves(_ value: Any) -> [[String: Any]] {
            guard let dict = value as? [String: Any] else { return [] }
            if let and = dict["and"] as? [Any] { return and.flatMap(leaves) }
            if let or = dict["or"] as? [Any] { return or.flatMap(leaves) }
            return [dict]
        }
        var grouped: [String: Set<String>] = [:]
        for dict in leaves(json) {
            guard let id = dict["property"] as? String else { continue }
            if let box = dict["checkbox"] as? [String: Any], let equals = box["equals"] as? Bool { grouped[id, default: []].insert(equals ? "true" : "false") }
            if let status = dict["status"] as? [String: Any], let equals = status["equals"] as? String { grouped[id, default: []].insert(equals) }
            if let select = dict["select"] as? [String: Any], let equals = select["equals"] as? String { grouped[id, default: []].insert(equals) }
        }
        return grouped.map { NotionFilterDraft(propertyID: $0.key, valueIDs: $0.value) }
    }
    init(propertyID: String = "", valueIDs: Set<String> = []) { self.propertyID = propertyID; self.valueIDs = valueIDs }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
