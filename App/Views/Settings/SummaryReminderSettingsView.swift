import SwiftUI

struct SummaryReminderSettingsView: View {
    @AppStorage(DailySummaryPreferences.morningMinuteKey) private var morningMinute = DailySummaryPreferences.defaultMorningMinute
    @AppStorage(DailySummaryPreferences.eveningMinuteKey) private var eveningMinute = DailySummaryPreferences.defaultEveningMinute
    @AppStorage(DailySummaryPreferences.remindersEnabledKey) private var remindersEnabled = false
    @State private var statusMessage = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DatePicker("早上总结", selection: minuteBinding($morningMinute), displayedComponents: .hourAndMinute)
            DatePicker("夜间总结", selection: minuteBinding($eveningMinute), displayedComponents: .hourAndMinute)
            Toggle("总结提醒", isOn: $remindersEnabled)

            if !statusMessage.isEmpty {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: morningMinute) { rescheduleIfNeeded() }
        .onChange(of: eveningMinute) { rescheduleIfNeeded() }
        .onChange(of: remindersEnabled) { _, enabled in
            if enabled {
                Task {
                    let granted = await SummaryReminderService.requestAuthorizationAndSchedule()
                    await MainActor.run {
                        if granted {
                            statusMessage = "每天会在设置的两个时间提醒。"
                        } else {
                            remindersEnabled = false
                            statusMessage = "提醒权限未开启，可前往系统设置允许通知。"
                        }
                    }
                }
            } else {
                SummaryReminderService.removeReminders()
                statusMessage = "总结提醒已关闭。"
            }
        }
    }

    private func minuteBinding(_ minute: Binding<Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: .now)
                    .addingTimeInterval(Double(minute.wrappedValue) * 60)
            },
            set: { date in
                let components = Calendar.current.dateComponents([.hour, .minute], from: date)
                minute.wrappedValue = (components.hour ?? 0) * 60 + (components.minute ?? 0)
            }
        )
    }

    private func rescheduleIfNeeded() {
        guard remindersEnabled else { return }
        Task { await SummaryReminderService.rescheduleIfAuthorized() }
    }
}
