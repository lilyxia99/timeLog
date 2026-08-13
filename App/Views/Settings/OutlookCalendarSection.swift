import SwiftUI
import SwiftData

/// Connects Outlook using delegated read-only Graph access, then subscribes
/// its default calendar through the same local mirror used by ICS feeds.
struct OutlookCalendarSection: View {
    @Environment(\.modelContext) private var context
    @Query private var subscriptions: [CalendarSubscription]
    @Query private var subscribedTodos: [SubscribedTodo]

    @State private var clientID = OutlookCalendarService.clientID
    @State private var working = false
    @State private var message: String?

    private var outlookSubscriptions: [CalendarSubscription] {
        subscriptions.filter { $0.source == "outlook" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Outlook 日历", systemImage: "calendar.badge.clock")
                .font(.headline)

            TextField("Microsoft App Client ID", text: $clientID)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: clientID) { OutlookCalendarService.clientID = clientID }

            if OutlookCalendarService.isConnected {
                Text("已授权，只会读取日历；不会向 Outlook 写入或修改任何事件。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("订阅默认日历") { addDefaultCalendar() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(working || !outlookSubscriptions.isEmpty)
                    Button("刷新 Outlook") { syncAll() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(working || outlookSubscriptions.isEmpty)
                    Spacer()
                    Button("退出登录", role: .destructive) { disconnect() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            } else {
                Button("登录 Outlook 并授权读取日历") { signIn() }
                    .buttonStyle(.borderedProminent)
                    .disabled(working || clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if working { ProgressView().controlSize(.small) }
            if let message {
                Text(message).font(.caption).foregroundStyle(.red)
            }

            ForEach(outlookSubscriptions) { subscription in
                HStack {
                    Toggle(subscription.title, isOn: Binding(
                        get: { subscription.enabled },
                        set: { subscription.enabled = $0; try? context.save() }
                    ))
                    Spacer()
                    Text("\(subscribedTodos.filter { $0.subscriptionID == subscription.id }.count) 项")
                        .font(.caption2).foregroundStyle(.secondary)
                    Button(role: .destructive) { remove(subscription) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
            }

            Text("首次使用：在 Microsoft Entra 管理中心注册 iOS/macOS 应用，Bundle ID 填 `com.homarr.timelog`；把生成的 Application (client) ID 粘贴到这里。权限只需 Delegated 的 Calendars.Read 和 User.Read。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 6)
    }

    private func signIn() {
        working = true
        message = nil
        Task { @MainActor in
            defer { working = false }
            do {
                try await OutlookAuthenticationService.signIn(clientID: clientID)
            } catch {
                message = error.localizedDescription
            }
        }
    }

    private func addDefaultCalendar() {
        let subscription = CalendarSubscription(
            url: "outlook://default-calendar",
            title: "Outlook 默认日历",
            source: "outlook",
            outlookCalendarID: "default"
        )
        context.insert(subscription)
        try? context.save()
        sync(subscription)
    }

    private func syncAll() {
        working = true
        Task { @MainActor in
            for subscription in outlookSubscriptions where subscription.enabled {
                await OutlookCalendarService.sync(subscription, in: context)
            }
            working = false
        }
    }

    private func sync(_ subscription: CalendarSubscription) {
        working = true
        Task { @MainActor in
            await OutlookCalendarService.sync(subscription, in: context)
            working = false
        }
    }

    private func remove(_ subscription: CalendarSubscription) {
        for todo in subscribedTodos where todo.subscriptionID == subscription.id { context.delete(todo) }
        context.delete(subscription)
        try? context.save()
    }

    private func disconnect() {
        OutlookCalendarService.disconnect()
        for subscription in outlookSubscriptions { remove(subscription) }
    }
}
