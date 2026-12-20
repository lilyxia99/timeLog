import SwiftUI
import SwiftData

struct EntryEditSheet: View {
    @Bindable var entry: TimeEntry
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Environment(NoteEditCenter.self) private var noteEditCenter
    @Environment(\.noteEditHost) private var noteEditHost
    @State private var draftNotes: String

    init(entry: TimeEntry) {
        self.entry = entry
        self._draftNotes = State(initialValue: entry.notes)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("开始 / 结束") {
                    DatePicker("开始", selection: $entry.startTs, displayedComponents: [.date, .hourAndMinute])
                    if entry.endTs != nil {
                        DatePicker("结束", selection: Binding(
                            get: { entry.endTs ?? entry.startTs },
                            set: { entry.endTs = $0 }
                        ), displayedComponents: [.date, .hourAndMinute])
                    }
                }
                Section("分类") {
                    Picker("分类", selection: Binding(
                        get: { entry.category?.id },
                        set: { newId in entry.category = categories.first { $0.id == newId } }
                    )) {
                        ForEach(categories) { category in
                            Text(category.name).tag(Optional(category.id))
                        }
                    }
                }
                Section("备注") {
                    // Same bottom panel as everywhere else.
                    Text(draftNotes.isEmpty ? "备注…" : draftNotes)
                        .foregroundStyle(draftNotes.isEmpty ? .secondary : .primary)
                        .frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            noteEditCenter.open(NoteEditRequest(
                                id: entry.id,
                                subtitle: entry.category?.name ?? "未分类",
                                initialText: draftNotes,
                                onCommit: { text in
                                    draftNotes = text
                                    commitNotes()
                                }
                            ), host: noteEditHost)
                        }
                }
                Button("删除该记录", role: .destructive) {
                    context.delete(entry)
                    publishActualTimeChange()
                    dismiss()
                }
            }
            .navigationTitle("编辑记录")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { commitNotes(); dismiss() }
                }
            }
        }
        .onChange(of: entry.startTs) { publishActualTimeChange() }
        .onChange(of: entry.endTs) { publishActualTimeChange() }
        .onDisappear { commitNotes() }
    }

    private func commitNotes() {
        guard draftNotes != entry.notes else { return }
        entry.notes = draftNotes
        publishActualTimeChange()
    }

    private func publishActualTimeChange() {
        WidgetRefresher.saveAndSyncActualTime(context)
    }
}
