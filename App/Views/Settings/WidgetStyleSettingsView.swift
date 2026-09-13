import SwiftUI
import WidgetKit
import SwiftData

struct WidgetStyleSettingsView: View {
    let categories: [Category]

    @Environment(\.modelContext) private var context

    @State private var hiddenCategoryIDs = WidgetStylePreferences.hiddenCategoryIDs()
    @State private var orderedCategoryIDs = WidgetStylePreferences.orderedCategoryIDs()
    @State private var pageCount = WidgetStylePreferences.pageCount()
    @State private var buttonSize = WidgetStylePreferences.buttonSize()
    @State private var todoTitleStyle = WidgetStylePreferences.todoTitleStyle()
    @State private var targetedCategoryID: UUID?
    @State private var lockFollowsHome = WidgetStylePreferences.lockScreenFollowsHome()
    @State private var lockCategoryIDs = WidgetStylePreferences.lockScreenCategoryIDs()

    private var visibleCategories: [Category] {
        let visible = categories.filter { !hiddenCategoryIDs.contains($0.id) }
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        var ordered = orderedCategoryIDs.compactMap { byID[$0] }
        let included = Set(ordered.map(\.id))
        ordered.append(contentsOf: visible.filter { !included.contains($0.id) })
        return ordered
    }

    private var hiddenCategories: [Category] {
        categories.filter { hiddenCategoryIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("小组件样式", systemImage: "rectangle.grid.2x2")
                .font(.headline)

            VStack(alignment: .leading, spacing: 8) {
                Text("分类页数")
                    .font(.subheadline)
                Picker("分类页数", selection: $pageCount) {
                    Text("1 页").tag(1)
                    Text("2 页").tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("按钮大小")
                    .font(.subheadline)
                Picker("按钮大小", selection: $buttonSize) {
                    ForEach(WidgetButtonSize.allCases) { size in
                        Text(size.title).tag(size)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("今日待办标题")
                    .font(.subheadline)
                Picker("今日待办标题", selection: $todoTitleStyle) {
                    ForEach(TodoWidgetTitleStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text("自动换行会显示更多标题内容；省略模式会在一行末尾显示 …，并容纳更多待办。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("小组件显示的分类")
                    .font(.subheadline)

                ForEach(visibleCategories) { category in
                    categoryToggle(category, isVisible: true)
                        .draggable(category.id.uuidString)
                        .dropDestination(for: String.self) { values, _ in
                            guard let value = values.first,
                                  let sourceID = UUID(uuidString: value) else { return false }
                            moveCategory(sourceID, before: category.id)
                            return true
                        } isTargeted: { targeted in
                            targetedCategoryID = targeted ? category.id : nil
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(targetedCategoryID == category.id ? Color.accentColor.opacity(0.12) : .clear)
                        )
                }

                ForEach(hiddenCategories) { category in
                    categoryToggle(category, isVisible: false)
                }

                Text("长按已显示的分类并拖动，可以调整小组件中的顺序。两页模式可在小组件里点击页码切换。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("锁屏小组件显示的分类")
                    .font(.subheadline)
                Picker("锁屏分类来源", selection: $lockFollowsHome) {
                    Text("跟随桌面小组件").tag(true)
                    Text("单独选择").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if !lockFollowsHome {
                    ForEach(categories) { category in
                        Toggle(isOn: lockSelectionBinding(for: category.id)) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color(hex: category.colorHex))
                                    .frame(width: 12, height: 12)
                                Text(category.name)
                                    .lineLimit(1)
                                if let index = lockCategoryIDs.firstIndex(of: category.id) {
                                    Spacer(minLength: 4)
                                    Text("\(index + 1)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    Text("锁屏与实时活动最多显示 12 个，按勾选顺序排列。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 6)
        .onAppear(perform: normalizeOrder)
        .onChange(of: pageCount) { _, value in
            WidgetStylePreferences.setPageCount(value)
            refreshWidget()
        }
        .onChange(of: buttonSize) { _, value in
            WidgetStylePreferences.setButtonSize(value)
            refreshWidget()
        }
        .onChange(of: todoTitleStyle) { _, value in
            WidgetStylePreferences.setTodoTitleStyle(value)
            refreshWidget()
        }
        .onChange(of: lockFollowsHome) { _, value in
            WidgetStylePreferences.setLockScreenFollowsHome(value)
            refreshWidget()
        }
    }

    private func lockSelectionBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { lockCategoryIDs.contains(id) },
            set: { selected in
                if selected {
                    if !lockCategoryIDs.contains(id),
                       lockCategoryIDs.count < WidgetStylePreferences.maximumLockScreenCategoryCount {
                        lockCategoryIDs.append(id)
                    }
                } else {
                    lockCategoryIDs.removeAll { $0 == id }
                }
                WidgetStylePreferences.setLockScreenCategoryIDs(lockCategoryIDs)
                refreshWidget()
            }
        )
    }

    private func categoryToggle(_ category: Category, isVisible: Bool) -> some View {
        Toggle(isOn: visibilityBinding(for: category.id)) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color(hex: category.colorHex))
                    .frame(width: 12, height: 12)
                Text(category.name)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isVisible {
                    Image(systemName: "line.3.horizontal")
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func visibilityBinding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { !hiddenCategoryIDs.contains(id) },
            set: { visible in
                if visible {
                    hiddenCategoryIDs.remove(id)
                    if !orderedCategoryIDs.contains(id) {
                        orderedCategoryIDs.append(id)
                    }
                } else {
                    hiddenCategoryIDs.insert(id)
                    orderedCategoryIDs.removeAll { $0 == id }
                }
                saveCategoryPreferences()
            }
        )
    }

    private func normalizeOrder() {
        let visibleIDs = categories.map(\.id).filter { !hiddenCategoryIDs.contains($0) }
        let existingIDs = Set(visibleIDs)
        orderedCategoryIDs = orderedCategoryIDs.filter(existingIDs.contains)
        let orderedSet = Set(orderedCategoryIDs)
        orderedCategoryIDs.append(contentsOf: visibleIDs.filter { !orderedSet.contains($0) })
        saveCategoryPreferences()
    }

    private func moveCategory(_ sourceID: UUID, before targetID: UUID) {
        var ids = visibleCategories.map(\.id)
        guard sourceID != targetID,
              let sourceIndex = ids.firstIndex(of: sourceID),
              let targetIndex = ids.firstIndex(of: targetID) else { return }
        ids.remove(at: sourceIndex)
        let insertionIndex = sourceIndex < targetIndex ? targetIndex - 1 : targetIndex
        ids.insert(sourceID, at: insertionIndex)
        orderedCategoryIDs = ids
        saveCategoryPreferences()
    }

    private func saveCategoryPreferences() {
        WidgetStylePreferences.setHiddenCategoryIDs(hiddenCategoryIDs)
        WidgetStylePreferences.setOrderedCategoryIDs(orderedCategoryIDs)
        refreshWidget()
    }

    private func refreshWidget() {
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.homeWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.lockScreenWidgetKind)
        WidgetCenter.shared.reloadTimelines(ofKind: AppGroup.todoWidgetKind)
        // The Live Activity's lock screen notification shares the lock screen
        // category selection; push an update so it re-renders immediately.
        WidgetRefresher.refreshAll(context: context)
    }
}
