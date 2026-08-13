import SwiftUI
import SwiftData

/// Lets the user opt in to individual calendars already present on iPhone.
/// Nothing is read or synced unless the user explicitly selects it.
struct DeviceCalendarSubscriptionSection: View {
    @Environment(\.modelContext) private var context
    @Query private var subscriptions: [CalendarSubscription]
    @Query private var subscribedTodos: [SubscribedTodo]

    @State private var choices: [DeviceCalendarService.CalendarChoice] = []
    @State private var selectedIDs: Set<String> = []
    @State private var showsPicker = false
    @State private var syncing = false
    @State private var error: String?

    private var deviceSubscriptions: [CalendarSubscription] {
        subscriptions.filter { $0.source == "device" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("iPhone 系统日历", systemImage: "calendar.badge.checkmark")
                .font(.headline)
            Text("手动选择要同步的日历。列表会显示所有系统日历，但只有你勾选的日历会被读取和同步。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack {
                Button("选择要同步的日历") { showCalendarPicker() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(syncing)
                if !deviceSubscriptions.isEmpty {
                    Button("刷新") { syncAll() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(syncing)
                }
                if syncing { ProgressView().controlSize(.small) }
            }

            ForEach(deviceSubscriptions) { subscription in
                HStack {
                    Toggle(subscription.title, isOn: Binding(
                        get: { subscription.enabled },
                        set: { subscription.enabled = $0; try? context.save() }
                    ))
                    Spacer()
                    Text("\(subscribedTodos.filter { $0.subscriptionID == subscription.id }.count) 项")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button(role: .destructive) { remove(subscription) } label: { Image(systemName: "trash") }
                        .buttonStyle(.borderless)
                }
            }

            if let error {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(.vertical, 6)
        .sheet(isPresented: $showsPicker) {
            NavigationStack {
                List(choices, selection: $selectedIDs) { choice in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.title)
                        Text(choice.sourceTitle).font(.caption).foregroundStyle(.secondary)
                    }
                    .tag(choice.id)
                }
                .navigationTitle("选择要同步的日历")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { showsPicker = false } }
                    ToolbarItem(placement: .confirmationAction) { Button("同步") { saveSelections() }.disabled(selectedIDs.isEmpty) }
                }
            }
        }
    }

    private func showCalendarPicker() {
        syncing = true
        error = nil
        Task { @MainActor in
            defer { syncing = false }
            do {
                try await DeviceCalendarService.requestAccess()
                choices = DeviceCalendarService.availableCalendars()
                selectedIDs = Set(deviceSubscriptions.compactMap(\.deviceCalendarID))
                if choices.isEmpty {
                    error = "没有找到可读取的系统日历。请确认该账户已在 iPhone「设置 > 日历 > 日历账户」中开启“日历”。"
                } else {
                    showsPicker = true
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func saveSelections() {
        let existing = Set(deviceSubscriptions.compactMap(\.deviceCalendarID))
        for choice in choices where selectedIDs.contains(choice.id) && !existing.contains(choice.id) {
            context.insert(CalendarSubscription(
                url: "eventkit://\(choice.id)",
                title: choice.title,
                source: "device",
                deviceCalendarID: choice.id
            ))
        }
        try? context.save()
        showsPicker = false
        syncAll()
    }

    private func syncAll() {
        syncing = true
        Task { @MainActor in
            await DeviceCalendarService.syncAll(in: context)
            syncing = false
        }
    }

    private func remove(_ subscription: CalendarSubscription) {
        for todo in subscribedTodos where todo.subscriptionID == subscription.id { context.delete(todo) }
        context.delete(subscription)
        try? context.save()
        AppGroup.markDataChanged()
    }
}
