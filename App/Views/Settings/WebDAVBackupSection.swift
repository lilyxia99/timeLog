import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct WebDAVBackupSection: View {
    @Environment(\.modelContext) private var context
    @Query private var categories: [Category]
    @Query private var entries: [TimeEntry]
    @Query private var plans: [PlanEntry]
    @Query private var memos: [Memo]
    @Query private var planCompletions: [PlanCompletion]
    @Query private var dailySummaries: [DailySummary]
    @Query private var scheduleSegments: [PlanScheduleSegment]
    @Query private var habitGoals: [HabitGoal]

    @State private var urlText: String = KeychainStore.load()?.url ?? ""
    @State private var username: String = KeychainStore.load()?.username ?? ""
    @State private var password: String = KeychainStore.load()?.password ?? ""
    @State private var statusMessage: String = ""
    @State private var transfer: Transfer?
    /// Re-reading the file after upload catches a truncated write, but doubles
    /// the bytes sent. Default on; turn off for roughly twice the speed.
    @AppStorage("webdavVerifyBackups") private var verifyBackups = true

    private struct Transfer {
        let phase: WebDAVPhase
        let fraction: Double?
    }
    @State private var showRestoreConfirm = false
    @State private var exportDocument: ExportDocument?
    @State private var exportFilename = "timelog-backup.json"
    @State private var exportType = UTType.json

    @State private var showImporter = false
    @State private var importFormat: BackupExporter.Format = .json
    @State private var pendingImportPayload: BackupPayload?
    @State private var showImportConfirm = false
    @State private var webDAVExpanded = false
    @State private var exportExpanded = false
    @State private var importExpanded = false
    @AppStorage(AutomaticBackupSchedule.enabledKey) private var automaticBackupEnabled = true
    @AppStorage(AutomaticBackupSchedule.lastSuccessKey) private var automaticBackupLastSuccess: Double = 0

    var body: some View {
        Section("数据管理") {
            DisclosureGroup(isExpanded: $webDAVExpanded) {
                TextField("服务器地址", text: $urlText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                TextField("用户名", text: $username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField("密码", text: $password)

                Toggle("每天自动备份", isOn: $automaticBackupEnabled)
                if automaticBackupLastSuccess > 0 {
                    Text("上次备份：\(Date(timeIntervalSince1970: automaticBackupLastSuccess).formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("保存一次 WebDAV 备份后，会每天自动备份。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Toggle("备份后回读核对", isOn: $verifyBackups)
                    .font(.callout)
                Text("开启时会在上传后把文件重新下载一遍逐字节比对，能发现写坏的备份，但传输量翻倍。关掉大约快一倍。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button("备份到 WebDAV") { Task { await backup() } }
                    .disabled(transfer != nil)
                Button("从 WebDAV 恢复", role: .destructive) { showRestoreConfirm = true }
                    .disabled(transfer != nil)
                    .confirmationDialog("确认覆盖本地数据？", isPresented: $showRestoreConfirm) {
                        Button("确认恢复", role: .destructive) { Task { await restore() } }
                        Button("取消", role: .cancel) {}
                    }

                transferProgress

                if !statusMessage.isEmpty {
                    Text(statusMessage).font(.caption).foregroundStyle(.secondary)
                }
            } label: {
                Label("WebDAV 备份", systemImage: "externaldrive.badge.icloud")
            }

            DisclosureGroup(isExpanded: $exportExpanded) {
                Button("导出 JSON") { export(.json) }
                Button("导出 Excel") { export(.excel) }
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
            }

            DisclosureGroup(isExpanded: $importExpanded) {
                Button("导入 JSON 文件") {
                    importFormat = .json
                    showImporter = true
                }
                Button("导入 Excel 文件") {
                    importFormat = .excel
                    showImporter = true
                }
            } label: {
                Label("导入", systemImage: "square.and.arrow.down")
            }
        }
        .fileExporter(
            isPresented: Binding(
                get: { exportDocument != nil },
                set: { if !$0 { exportDocument = nil } }
            ),
            document: exportDocument,
            contentType: exportType,
            defaultFilename: exportFilename
        ) { result in
            if case .failure(let error) = result {
                statusMessage = "导出失败：\(error.localizedDescription)"
            }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            handleImportResult(result)
        }
        .confirmationDialog(
            "导入将覆盖现有数据，确认继续？",
            isPresented: $showImportConfirm,
            titleVisibility: .visible
        ) {
            Button("确认导入", role: .destructive) {
                if let payload = pendingImportPayload {
                    applyPayload(payload)
                    pendingImportPayload = nil
                }
            }
            Button("取消", role: .cancel) { pendingImportPayload = nil }
        } message: {
            Text("此操作会删除所有当前数据并替换为导入文件中的内容。")
        }
    }

    private func currentPayload() -> BackupPayload {
        BackupPayload(
            categories: categories.map {
                BackupPayload.CategoryDTO(id: $0.id, name: $0.name, colorHex: $0.colorHex, sortOrder: $0.sortOrder)
            },
            entries: entries.map {
                BackupPayload.EntryDTO(id: $0.id, categoryId: $0.category?.id, linkedPlanId: $0.linkedPlan?.id, startTs: $0.startTs, endTs: $0.endTs, notes: $0.notes)
            },
            plans: plans.map {
                BackupPayload.PlanDTO(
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
                BackupPayload.MemoDTO(id: $0.id, date: $0.date, text: $0.text, done: $0.done)
            },
            planCompletions: planCompletions.map { completion in
                BackupPayload.PlanCompletionDTO(
                    id: completion.id,
                    planId: completion.planID,
                    date: completion.date,
                    dayKey: completion.dayKey
                )
            },
            dailySummaries: dailySummaries.map {
                BackupPayload.DailySummaryDTO(id: $0.id, date: $0.date, kindRaw: $0.kindRaw, text: $0.text)
            },
            habitGoals: habitGoals.map(BackupPayload.HabitGoalDTO.init(goal:))
        )
    }

    private func backup() async {
        guard let url = URL(string: urlText) else { statusMessage = "地址无效"; return }
        KeychainStore.save(username: username, password: password, url: urlText)
        statusMessage = "正在同步日历…"
        await CalendarSubscriptionService.syncAll(in: context)
        await DeviceCalendarService.syncAll(in: context)
        WidgetRefresher.refreshWidgetsOnly(context: context)
        transfer = Transfer(phase: .uploading, fraction: 0)
        defer { transfer = nil }
        do {
            let payload = try BackupPayload.make(in: context)
            try await WebDAVClient.backup(
                payload,
                to: url,
                username: username,
                password: password,
                verify: verifyBackups,
                onProgress: report
            )
            AutomaticBackupService.markSucceeded()
            let time = Date.now.formatted(date: .omitted, time: .standard)
            statusMessage = verifyBackups
                ? "备份成功，已从服务器回读核对（\(time)）"
                : "备份成功（\(time)）"
        } catch {
            statusMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    private func restore() async {
        guard let url = URL(string: urlText) else { statusMessage = "地址无效"; return }
        transfer = Transfer(phase: .downloading, fraction: 0)
        defer { transfer = nil }
        do {
            let payload = try await WebDAVClient.restore(
                from: url,
                username: username,
                password: password,
                onProgress: report
            )
            applyPayload(payload)
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    /// Progress arrives off the main actor; hop back before touching state.
    private nonisolated func report(_ phase: WebDAVPhase, _ fraction: Double?) {
        Task { @MainActor in
            transfer = Transfer(phase: phase, fraction: fraction)
        }
    }

    @ViewBuilder
    private var transferProgress: some View {
        if let transfer {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(transfer.phase.label)
                        .font(.caption)
                    Spacer()
                    if let fraction = transfer.fraction {
                        Text("\(Int(fraction * 100))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if let fraction = transfer.fraction {
                    ProgressView(value: min(max(fraction, 0), 1))
                } else {
                    // No content length from the server — show motion, not a lie.
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func export(_ format: BackupExporter.Format) {
        do {
            let payload = currentPayload()
            let data = try BackupExporter.data(for: payload, format: format)
            exportDocument = ExportDocument(data: data)
            switch format {
            case .json:
                exportType = .json
                exportFilename = "timelog-backup.json"
            case .excel:
                exportType = UTType(filenameExtension: "xlsx") ?? .data
                exportFilename = "timelog-backup.xlsx"
            }
        } catch {
            statusMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Import

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            guard url.startAccessingSecurityScopedResource() else {
                statusMessage = "无法访问所选文件"
                return
            }
            defer { url.stopAccessingSecurityScopedResource() }
            do {
                let data = try Data(contentsOf: url)
                let detectedFormat: BackupExporter.Format = url.pathExtension.lowercased() == "xlsx" ? .excel : .json
                let payload = try BackupExporter.payload(from: data, format: detectedFormat)
                pendingImportPayload = payload
                showImportConfirm = true
                statusMessage = "已读取文件：\(payload.categories.count) 个分类，\(payload.entries.count) 条时间记录，\(payload.plans.count) 个待办"
            } catch {
                statusMessage = "导入解析失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            statusMessage = "选择文件失败：\(error.localizedDescription)"
        }
    }

    private func applyPayload(_ payload: BackupPayload) {
        // Detach every cross-model reference first, so nothing is left pointing
        // at a row that is about to disappear.
        for entry in entries {
            entry.setLinkedPlan(nil)
            context.delete(entry)
        }
        for completion in planCompletions {
            completion.plan = nil
            context.delete(completion)
        }
        for segment in scheduleSegments { context.delete(segment) }
        for summary in dailySummaries { context.delete(summary) }
        for plan in plans { context.delete(plan) }
        for memo in memos { context.delete(memo) }
        for goal in habitGoals { context.delete(goal) }
        for category in categories { context.delete(category) }

        // Commit the wipe on its own. A backup restores rows under their
        // original ids, and `@Attribute(.unique)` rejects an insert that
        // collides with a row still pending deletion in the same save — which
        // made the whole restore fail instead of replacing the data.
        do {
            try context.save()
        } catch {
            statusMessage = "导入失败（清空旧数据时）：\(error.localizedDescription)"
            return
        }

        var categoryLookup: [UUID: Category] = [:]
        var planLookup: [UUID: PlanEntry] = [:]
        for dto in payload.categories {
            let category = Category(id: dto.id, name: dto.name, colorHex: dto.colorHex, sortOrder: dto.sortOrder)
            context.insert(category)
            categoryLookup[dto.id] = category
        }
        for dto in payload.plans {
            let plan = PlanEntry(
                id: dto.id,
                category: dto.categoryId.flatMap { categoryLookup[$0] },
                date: dto.date,
                startMin: dto.startMin,
                endMin: dto.endMin,
                todo: dto.todo,
                done: dto.done,
                repeatType: dto.repeatType,
                everyN: dto.everyN,
                weekdayMask: dto.weekdayMask,
                monthlyDay: dto.monthlyDay,
                monthlyNth: dto.monthlyNth,
                monthlyWeekday: dto.monthlyWeekday
            )
            context.insert(plan)
            planLookup[dto.id] = plan
        }
        for dto in payload.memos {
            context.insert(Memo(id: dto.id, date: dto.date, text: dto.text, done: dto.done))
        }
        for dto in payload.planCompletions {
            guard let plan = planLookup[dto.planId] else { continue }
            let completion = PlanCompletion(id: dto.id, plan: plan, date: dto.date)
            if let dayKey = dto.dayKey { completion.dayKey = dayKey }
            context.insert(completion)
        }
        for dto in payload.dailySummaries {
            let kind = DailySummaryKind(rawValue: dto.kindRaw) ?? .morning
            context.insert(DailySummary(id: dto.id, date: dto.date, kind: kind, text: dto.text))
        }
        for dto in payload.habitGoals {
            context.insert(HabitGoal(dto: dto))
        }
        for dto in payload.entries {
            let entry = TimeEntry(
                id: dto.id,
                category: dto.categoryId.flatMap { categoryLookup[$0] },
                linkedPlan: dto.linkedPlanId.flatMap { planLookup[$0] },
                startTs: dto.startTs,
                endTs: dto.endTs,
                notes: dto.notes
            )
            context.insert(entry)
        }
        do {
            try context.save()
            AppGroup.markDataChanged()
            WidgetRefresher.refreshAll(context: context)
            statusMessage = "导入成功"
        } catch {
            statusMessage = "导入保存失败：\(error.localizedDescription)"
        }
    }
}
