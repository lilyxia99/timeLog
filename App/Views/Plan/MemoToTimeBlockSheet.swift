import SwiftUI
import SwiftData

/// Sheet to turn a plain `Memo` into an actual time block. The start time
/// defaults to the end of the last time block that day; the user can adjust the
/// category and the exact time range before confirming.
struct MemoToTimeBlockSheet: View {
    let memo: Memo
    let day: Date
    let defaultStartMin: Int

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    private let dayStart: Date

    @State private var category: Category?
    @State private var startDate: Date
    @State private var endDate: Date

    init(memo: Memo, day: Date, defaultStartMin: Int) {
        self.memo = memo
        self.day = day
        self.defaultStartMin = defaultStartMin
        let ds = Calendar.current.startOfDay(for: day)
        self.dayStart = ds
        _category = State(initialValue: nil)
        _startDate = State(initialValue: ds.addingTimeInterval(Double(defaultStartMin) * 60))
        _endDate = State(initialValue: ds.addingTimeInterval(Double(min(1440, defaultStartMin + 30)) * 60))
    }

    private var startMin: Int { max(0, Int(startDate.timeIntervalSince(dayStart) / 60)) }
    private var endMin: Int { max(0, Int(endDate.timeIntervalSince(dayStart) / 60)) }

    var body: some View {
        NavigationStack {
            Form {
                Section("待办内容") {
                    Text(memo.text.isEmpty ? "（空白待办）" : memo.text)
                        .font(.callout)
                }
                Section("时间块设置") {
                    Picker("分类", selection: $category) {
                        Text("请选择分类").tag(Category?.none)
                        ForEach(categories) { cat in
                            Text(cat.name).tag(Category?.some(cat))
                        }
                    }
                    DatePicker("开始", selection: $startDate, displayedComponents: [.hourAndMinute])
                    DatePicker("结束", selection: $endDate, displayedComponents: [.hourAndMinute])
                }
                Section {
                    Button("创建时间块") {
                        guard let cat = category, endMin > startMin else { return }
                        MemoConversion.convert(memo, day: day, category: cat, startMin: startMin, endMin: endMin, in: context)
                        dismiss()
                    }
                    .disabled(category == nil || endMin <= startMin)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .navigationTitle("转为时间块")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
