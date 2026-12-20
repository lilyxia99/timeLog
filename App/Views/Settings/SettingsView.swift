import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allEntries: [TimeEntry]
    @Query private var allPlans: [PlanEntry]
    @AppStorage("appAppearance", store: UserDefaults(suiteName: AppGroup.id)) private var appearanceRaw = AppAppearance.system.rawValue
    @AppStorage("timelineGranularity") private var timelineGranularity = 15
    @AppStorage("liveActivityEnabled", store: UserDefaults(suiteName: AppGroup.id)) private var liveActivityEnabled = true
    @AppStorage("dynamicIslandEnabled", store: UserDefaults(suiteName: AppGroup.id)) private var dynamicIslandEnabled = true
    @AppStorage("memoAutoSort") private var memoAutoSort = true
    @AppStorage("memoAutoHideDone") private var memoAutoHideDone = false
    @State private var displayExpanded = true
    @State private var categoriesExpanded = true
    @State private var summariesExpanded = true
    @State private var liveActivityExpanded = true
    @State private var memoTodosExpanded = true
    @State private var calendarExpanded = false
    @State private var noteShortcutExpanded = false
    @AppStorage(NoteShortcut.nameKey, store: UserDefaults(suiteName: AppGroup.id))
    private var noteShortcutName = ""
    @State private var isRestartingActivity = false
    @State private var restartResult: String?

    private var appearance: Binding<AppAppearance> {
        Binding(
            get: { AppAppearance(rawValue: appearanceRaw) ?? .system },
            set: { appearanceRaw = $0.rawValue }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                #if DEBUG && targetEnvironment(simulator)
                NavigationLink("网页联调（本机测试库）") { LocalSyncPreview() }
                #endif
                Section("设置项目") {
                    DisclosureGroup(isExpanded: $displayExpanded) {
                        Picker("外观", selection: appearance) {
                            ForEach(AppAppearance.allCases) { appearance in
                                Text(appearance.title).tag(appearance)
                            }
                        }
                        Picker("时间轴精细度", selection: $timelineGranularity) {
                            ForEach([5, 10, 15, 20, 30, 60], id: \.self) { minute in
                                Text("\(minute) 分钟").tag(minute)
                            }
                        }
                    } label: {
                        Label("显示", systemImage: "circle.lefthalf.filled")
                    }

                    DisclosureGroup(isExpanded: $categoriesExpanded) {
                        ForEach(categories) { category in
                            CategoryRowView(
                                category: category,
                                isFirst: category.id == categories.first?.id,
                                isLast: category.id == categories.last?.id,
                                onMoveUp: { CategoryOrdering.moveUp(category.id, in: categories); saveCategories() },
                                onMoveDown: { CategoryOrdering.moveDown(category.id, in: categories); saveCategories() },
                                onDelete: { deleteCategory(category) },
                                onChange: saveCategories
                            )
                        }
                        Button("+ 新增分类") {
                            let newCategory = Category(
                                name: "新分类",
                                colorHex: CategoryOrdering.nextPaletteColor(existingCount: categories.count),
                                sortOrder: categories.count
                            )
                            context.insert(newCategory)
                            saveCategories()
                        }

                        Divider()
                        WidgetStyleSettingsView(categories: categories)
                    } label: {
                        Label("分类与小组件", systemImage: "square.grid.2x2")
                    }

                    DisclosureGroup(isExpanded: $summariesExpanded) {
                        SummaryReminderSettingsView()
                    } label: {
                        Label("每日总结与提醒", systemImage: "bell.badge")
                    }

                    DisclosureGroup(isExpanded: $liveActivityExpanded) {
                        Toggle("实时活动（锁屏）", isOn: $liveActivityEnabled)
                        Toggle("灵动岛", isOn: $dynamicIslandEnabled)
                            .disabled(true)

                        Button {
                            restartLiveActivity()
                        } label: {
                            HStack {
                                Label("立即重启实时活动", systemImage: "arrow.clockwise")
                                Spacer()
                                if isRestartingActivity {
                                    ProgressView()
                                }
                            }
                        }
                        .disabled(!liveActivityEnabled || isRestartingActivity)

                        if let restartResult {
                            Text(restartResult)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Text("实时活动开启时，支持的 iPhone 会同时显示灵动岛。iOS 不提供可靠的“只保留锁屏、单独关闭灵动岛”接口，因此这里始终随实时活动开启。若显示消失，请在正在计时期间点「立即重启实时活动」。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("实时活动", systemImage: "livephoto")
                    }

                    DisclosureGroup(isExpanded: $noteShortcutExpanded) {
                        TextField("快捷指令名称（留空则打开 App）", text: $noteShortcutName)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: noteShortcutName) {
                                WidgetRefresher.reloadWidgetTimelines()
                            }
                        Text("""
                        ✎ 按钮会运行这个名字的快捷指令。iOS 不允许小组件自己弹出键盘，\
                        所以想「不打开 App 就填备注」要借助快捷指令：在「快捷指令」App 里新建一个，\
                        第一步选「请求输入」，第二步选本 App 的「修改当前记录备注」，把输入接到备注参数、\
                        并打开「追加到原备注」。把它的名字填在上面即可。留空则打开 App 定位到备注框。

                        这里是全局默认值。桌面和锁屏小组件还可以各自单独设置——长按小组件选「编辑小组件」，\
                        里面填的名字优先于这里。实时活动没有编辑界面，只用这里的设置。
                        """)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("小组件备注按钮", systemImage: "square.and.pencil")
                    }

                    DisclosureGroup(isExpanded: $calendarExpanded) {
                        CalendarSubscriptionSection()
                        Divider().padding(.vertical, 4)
                        DeviceCalendarSubscriptionSection()
                        Divider().padding(.vertical, 4)
                        OutlookCalendarSection()
                        Divider().padding(.vertical, 4)
                        NotionCalendarSection()
                    } label: {
                        Label("订阅日历", systemImage: "calendar")
                    }

                    DisclosureGroup(isExpanded: $memoTodosExpanded) {
                        Toggle("已完成的待办自动排到菜单最底部", isOn: $memoAutoSort)
                        Toggle("已完成的待办自动从菜单消失", isOn: $memoAutoHideDone)
                        Text("普通待办菜单直接覆盖在时间轴上。开启自动排序后，划掉的待办会沉到菜单底部；开启自动消失后，划掉的待办将不再显示在菜单里。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } label: {
                        Label("待办（普通待办）", systemImage: "checklist")
                    }
                }
                WebDAVBackupSection()
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: liveActivityEnabled) { _, enabled in
                Task { @MainActor in
                    if enabled {
                        WidgetRefresher.refreshAll(context: context)
                    } else {
                        await WidgetRefresher.endAllActivities()
                    }
                }
            }
            .onChange(of: dynamicIslandEnabled) { _, _ in
                Task { @MainActor in
                    guard LiveActivityPreferences.liveActivityEnabled() else { return }
                    WidgetRefresher.refreshAll(context: context)
                }
            }
        }
    }

    private func restartLiveActivity() {
        // This button is explicitly the recovery action for both Lock Screen
        // and Dynamic Island. Previously it could report a successful restart
        // while the separate island preference remained false, causing the
        // widget extension to intentionally render an empty island.
        liveActivityEnabled = true
        dynamicIslandEnabled = true
        LiveActivityPreferences.setLiveActivityEnabled(true)
        LiveActivityPreferences.setDynamicIslandEnabled(true)
        isRestartingActivity = true
        restartResult = nil
        Task { @MainActor in
            // Give the App Group preference write a moment to become visible
            // to the separately-running widget extension before requesting it.
            try? await Task.sleep(for: .milliseconds(150))
            let result = await WidgetRefresher.restartActivity(context: context)
            isRestartingActivity = false
            restartResult = result == .restarted
                ? "实时活动已重新创建。如果锁屏出现“允许 TimeLog 实时活动”，请点允许，灵动岛才会显示。"
                : result.message
        }
    }

    private func saveCategories() {
        try? context.save()
        WidgetRefresher.refreshWidgetsOnly(context: context)
    }

    private func deleteCategory(_ category: Category) {
        let categoryID = category.id
        for entry in allEntries where entry.category?.id == categoryID {
            entry.category = nil
        }
        for plan in allPlans where plan.category?.id == categoryID {
            plan.category = nil
        }
        try? context.save()
        context.delete(category)
        saveCategories()
    }
}
