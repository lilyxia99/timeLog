import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    var body: some View {
        NavigationStack {
            List {
                Section("分类管理") {
                    ForEach(categories) { category in
                        CategoryRowView(
                            category: category,
                            isFirst: category.id == categories.first?.id,
                            isLast: category.id == categories.last?.id,
                            onMoveUp: { CategoryOrdering.moveUp(category.id, in: categories); try? context.save() },
                            onMoveDown: { CategoryOrdering.moveDown(category.id, in: categories); try? context.save() },
                            onDelete: { context.delete(category); try? context.save() }
                        )
                    }
                    Button("+ 新增分类") {
                        let newCategory = Category(
                            name: "新分类",
                            colorHex: CategoryOrdering.nextPaletteColor(existingCount: categories.count),
                            sortOrder: categories.count
                        )
                        context.insert(newCategory)
                        try? context.save()
                    }
                }
                WebDAVBackupSection()
            }
            .navigationTitle("设置")
        }
    }
}
