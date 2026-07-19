import SwiftUI
import SwiftData

struct WebDAVBackupSection: View {
    @Environment(\.modelContext) private var context
    @Query private var categories: [Category]
    @Query private var entries: [TimeEntry]

    @State private var urlText: String = KeychainStore.load()?.url ?? ""
    @State private var username: String = KeychainStore.load()?.username ?? ""
    @State private var password: String = ""
    @State private var statusMessage: String = ""
    @State private var showRestoreConfirm = false

    var body: some View {
        Section("WebDAV 备份") {
            TextField("服务器地址", text: $urlText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            TextField("用户名", text: $username)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            SecureField("密码", text: $password)

            Button("备份到WebDAV") { Task { await backup() } }
            Button("从WebDAV恢复", role: .destructive) { showRestoreConfirm = true }
                .confirmationDialog("确认覆盖本地数据？", isPresented: $showRestoreConfirm) {
                    Button("确认恢复", role: .destructive) { Task { await restore() } }
                    Button("取消", role: .cancel) {}
                }

            if !statusMessage.isEmpty {
                Text(statusMessage).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func currentPayload() -> BackupPayload {
        BackupPayload(
            categories: categories.map {
                BackupPayload.CategoryDTO(id: $0.id, name: $0.name, colorHex: $0.colorHex, sortOrder: $0.sortOrder)
            },
            entries: entries.map {
                BackupPayload.EntryDTO(id: $0.id, categoryId: $0.category?.id, startTs: $0.startTs, endTs: $0.endTs, notes: $0.notes)
            }
        )
    }

    private func backup() async {
        guard let url = URL(string: urlText) else { statusMessage = "地址无效"; return }
        KeychainStore.save(username: username, password: password, url: urlText)
        do {
            try await WebDAVClient.backup(currentPayload(), to: url, username: username, password: password)
            statusMessage = "备份成功"
        } catch {
            statusMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    private func restore() async {
        guard let url = URL(string: urlText) else { statusMessage = "地址无效"; return }
        do {
            let payload = try await WebDAVClient.restore(from: url, username: username, password: password)
            for entry in entries { context.delete(entry) }
            for category in categories { context.delete(category) }
            var categoryLookup: [UUID: Category] = [:]
            for dto in payload.categories {
                let category = Category(id: dto.id, name: dto.name, colorHex: dto.colorHex, sortOrder: dto.sortOrder)
                context.insert(category)
                categoryLookup[dto.id] = category
            }
            for dto in payload.entries {
                let entry = TimeEntry(
                    id: dto.id,
                    category: dto.categoryId.flatMap { categoryLookup[$0] },
                    startTs: dto.startTs,
                    endTs: dto.endTs,
                    notes: dto.notes
                )
                context.insert(entry)
            }
            try context.save()
            statusMessage = "恢复成功"
        } catch {
            statusMessage = "恢复失败：\(error.localizedDescription)"
        }
    }
}
