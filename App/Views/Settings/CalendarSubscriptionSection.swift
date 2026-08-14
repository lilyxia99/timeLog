import SwiftUI
import SwiftData

/// Subscribe to read-only online calendars (ICS / webcal) whose events show up
/// alongside the app's own todos.
struct CalendarSubscriptionSection: View {
    @Environment(\.modelContext) private var context
    @Query private var subscriptions: [CalendarSubscription]
    @Query private var subscribedTodos: [SubscribedTodo]

    @State private var newURL = ""
    @State private var newTitle = ""
    @State private var syncing = false
    /// Which subscription's colour grid is open, if any.
    @State private var editingColorFor: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("订阅日历", systemImage: "calendar.badge.plus")
                .font(.headline)

            ForEach(subscriptions) { subscription in
                subscriptionRow(subscription)
            }

            VStack(alignment: .leading, spacing: 7) {
                TextField("日历名称（可留空）", text: $newTitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                TextField("订阅网址（ICS 或 webcal://）", text: $newURL)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                HStack {
                    Button("添加并同步") { addSubscription() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(CalendarSubscriptionService.normalizedURL(newURL) == nil || syncing)
                    Spacer()
                    if !subscriptions.isEmpty {
                        Button("全部刷新") { syncAll() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(syncing)
                    }
                    if syncing { ProgressView().controlSize(.small) }
                }
            }

            Text("只读订阅：日历里的事件会作为待办出现在「计划」里，标题和时间跟随日历更新。完成状态只存在本机，刷新不会被覆盖。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    private func subscriptionRow(_ subscription: CalendarSubscription) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle(isOn: Binding(
                    get: { subscription.enabled },
                    set: { subscription.enabled = $0; try? context.save() }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(subscription.title)
                            .font(.subheadline)
                            .lineLimit(1)
                        Text(subscription.url)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Button {
                    editingColorFor = editingColorFor == subscription.id ? nil : subscription.id
                } label: {
                    Circle()
                        .fill(Color(hex: subscription.colorHex))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().strokeBorder(Color(.systemGray3), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("日历颜色")

                Button(role: .destructive) {
                    removeSubscription(subscription)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if editingColorFor == subscription.id {
                ColorPickerGrid(selected: subscription.colorHex) { hex in
                    subscription.colorHex = hex
                    try? context.save()
                    WidgetRefresher.saveAndSyncWidgets(context)
                }
                .padding(.top, 2)
            }

            HStack(spacing: 6) {
                let count = subscribedTodos.filter { $0.subscriptionID == subscription.id }.count
                Text("\(count) 个事件")
                if let error = subscription.lastError {
                    Text("· \(error)")
                        .foregroundStyle(.red)
                        .lineLimit(1)
                } else if let fetched = subscription.lastFetched {
                    Text("· 更新于 \(fetched.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func addSubscription() {
        guard let url = CalendarSubscriptionService.normalizedURL(newURL) else { return }
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let subscription = CalendarSubscription(
            url: url.absoluteString,
            title: title.isEmpty ? (url.host ?? "订阅日历") : title
        )
        context.insert(subscription)
        try? context.save()
        newURL = ""
        newTitle = ""
        sync(subscription)
    }

    /// Deletes the subscription together with the todos it brought in, so no
    /// orphans are left behind.
    private func removeSubscription(_ subscription: CalendarSubscription) {
        for todo in subscribedTodos where todo.subscriptionID == subscription.id {
            context.delete(todo)
        }
        context.delete(subscription)
        try? context.save()
        AppGroup.markDataChanged()
    }

    private func sync(_ subscription: CalendarSubscription) {
        syncing = true
        Task { @MainActor in
            await CalendarSubscriptionService.sync(subscription, in: context)
            syncing = false
        }
    }

    private func syncAll() {
        syncing = true
        Task { @MainActor in
            await CalendarSubscriptionService.syncAll(in: context)
            syncing = false
        }
    }
}
