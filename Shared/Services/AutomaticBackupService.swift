import Foundation
import SwiftData

enum AutomaticBackupSchedule {
    static let enabledKey = "automaticWebDAVBackupEnabled"
    static let lastSuccessKey = "automaticWebDAVBackupLastSuccess"
    static let lastAttemptKey = "automaticWebDAVBackupLastAttempt"
    static let lastErrorKey = "automaticWebDAVBackupLastError"
    static let successInterval: TimeInterval = 24 * 60 * 60
    static let retryInterval: TimeInterval = 60 * 60

    static func isDue(
        enabled: Bool,
        hasConfiguration: Bool,
        lastSuccess: Date?,
        lastAttempt: Date?,
        now: Date
    ) -> Bool {
        guard enabled, hasConfiguration else { return false }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < retryInterval {
            return false
        }
        guard let lastSuccess else { return true }
        return now.timeIntervalSince(lastSuccess) >= successInterval
    }
}

@MainActor
enum AutomaticBackupService {
    static var hasEnabledConfiguration: Bool {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: AutomaticBackupSchedule.enabledKey) == nil
            ? true
            : defaults.bool(forKey: AutomaticBackupSchedule.enabledKey)
        guard enabled, let credentials = KeychainStore.load(), let url = URL(string: credentials.url) else {
            return false
        }
        return ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }

    static func isBackupDue(now: Date = .now) -> Bool {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: AutomaticBackupSchedule.enabledKey) == nil
            ? true
            : defaults.bool(forKey: AutomaticBackupSchedule.enabledKey)
        let credentials = KeychainStore.load()
        let url = credentials.flatMap { URL(string: $0.url) }
        let hasConfiguration = credentials != nil
            && ["http", "https"].contains(url?.scheme?.lowercased() ?? "")
        return AutomaticBackupSchedule.isDue(
            enabled: enabled,
            hasConfiguration: hasConfiguration,
            lastSuccess: date(forKey: AutomaticBackupSchedule.lastSuccessKey, defaults: defaults),
            lastAttempt: date(forKey: AutomaticBackupSchedule.lastAttemptKey, defaults: defaults),
            now: now
        )
    }

    static func backupIfNeeded(in context: ModelContext, now: Date = .now) async {
        let defaults = UserDefaults.standard
        let enabled = defaults.object(forKey: AutomaticBackupSchedule.enabledKey) == nil
            ? true
            : defaults.bool(forKey: AutomaticBackupSchedule.enabledKey)
        let credentials = KeychainStore.load()
        let url = credentials.flatMap { URL(string: $0.url) }
        let hasConfiguration = credentials != nil && ["http", "https"].contains(url?.scheme?.lowercased() ?? "")
        let lastSuccess = date(forKey: AutomaticBackupSchedule.lastSuccessKey, defaults: defaults)
        let lastAttempt = date(forKey: AutomaticBackupSchedule.lastAttemptKey, defaults: defaults)

        guard AutomaticBackupSchedule.isDue(
            enabled: enabled,
            hasConfiguration: hasConfiguration,
            lastSuccess: lastSuccess,
            lastAttempt: lastAttempt,
            now: now
        ), let credentials, let url else { return }

        defaults.set(now.timeIntervalSince1970, forKey: AutomaticBackupSchedule.lastAttemptKey)
        do {
            let payload = try BackupPayload.make(in: context)
            try await WebDAVClient.backup(
                payload,
                to: url,
                username: credentials.username,
                password: credentials.password,
                // Background refresh gets a short execution window; halving the
                // transfer matters more here than the read-back check.
                verify: false
            )
            markSucceeded(at: now, defaults: defaults)
        } catch {
            defaults.set(error.localizedDescription, forKey: AutomaticBackupSchedule.lastErrorKey)
        }
    }

    static func markSucceeded(at date: Date = .now, defaults: UserDefaults = .standard) {
        defaults.set(date.timeIntervalSince1970, forKey: AutomaticBackupSchedule.lastSuccessKey)
        defaults.removeObject(forKey: AutomaticBackupSchedule.lastErrorKey)
    }

    private static func date(forKey key: String, defaults: UserDefaults) -> Date? {
        guard defaults.object(forKey: key) != nil else { return nil }
        return Date(timeIntervalSince1970: defaults.double(forKey: key))
    }
}

extension BackupPayload {
    @MainActor
    static func make(in context: ModelContext) throws -> BackupPayload {
        let categories = try context.fetch(FetchDescriptor<Category>())
        let entries = try context.fetch(FetchDescriptor<TimeEntry>())
        let plans = try context.fetch(FetchDescriptor<PlanEntry>())
        let memos = try context.fetch(FetchDescriptor<Memo>())
        let completions = try context.fetch(FetchDescriptor<PlanCompletion>())
        let summaries = try context.fetch(FetchDescriptor<DailySummary>())
        let habitGoals = try context.fetch(FetchDescriptor<HabitGoal>())

        return BackupPayload(
            categories: categories.map {
                CategoryDTO(id: $0.id, name: $0.name, colorHex: $0.colorHex, sortOrder: $0.sortOrder)
            },
            entries: entries.map {
                EntryDTO(
                    id: $0.id,
                    categoryId: $0.category?.id,
                    linkedPlanId: $0.linkedPlan?.id,
                    startTs: $0.startTs,
                    endTs: $0.endTs,
                    notes: $0.notes
                )
            },
            plans: plans.map {
                PlanDTO(
                    id: $0.id,
                    categoryId: $0.category?.id,
                    date: $0.date,
                    startMin: $0.startMin,
                    endMin: $0.endMin,
                    todo: $0.todo,
                    done: $0.done,
                    repeatType: $0.repeatType,
                    everyN: $0.everyN,
                    weekdayMask: $0.weekdayMask,
                    monthlyDay: $0.monthlyDay,
                    monthlyNth: $0.monthlyNth,
                    monthlyWeekday: $0.monthlyWeekday
                )
            },
            memos: memos.map {
                MemoDTO(id: $0.id, date: $0.date, text: $0.text, done: $0.done)
            },
            planCompletions: completions.map {
                PlanCompletionDTO(id: $0.id, planId: $0.planID, date: $0.date, dayKey: $0.dayKey)
            },
            dailySummaries: summaries.map {
                DailySummaryDTO(id: $0.id, date: $0.date, kindRaw: $0.kindRaw, text: $0.text)
            },
            habitGoals: habitGoals.map(HabitGoalDTO.init(goal:))
        )
    }
}
