import SwiftUI
import SwiftData

struct EntryEditSheet: View {
    @Bindable var entry: TimeEntry
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    var body: some View {
        NavigationStack {
            Form {
                Section("开始 / 结束") {
                    DatePicker("开始", selection: $entry.startTs, displayedComponents: [.hourAndMinute])
                    if entry.endTs != nil {
                        DatePicker("结束", selection: Binding(
                            get: { entry.endTs ?? entry.startTs },
                            set: { entry.endTs = $0 }
                        ), displayedComponents: [.hourAndMinute])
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
                    TextField("备注…自动保存", text: $entry.notes)
                }
                Button("删除该记录", role: .destructive) {
                    context.delete(entry)
                    try? context.save()
                    dismiss()
                }
            }
            .navigationTitle("编辑记录")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { try? context.save(); dismiss() }
                }
            }
        }
    }
}
