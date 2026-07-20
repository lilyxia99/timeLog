import SwiftUI
import SwiftData

struct PlanTodoListView: View {
    let day: Date
    @Environment(\.modelContext) private var context
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query private var allPlans: [PlanEntry]
    @Query private var allMemos: [Memo]

    @State private var expandedPlanID: UUID?

    private var dayPlans: [PlanEntry] {
        allPlans
            .filter { PlanRecurrence.occurs($0, on: day) }
            .sorted { $0.startMin < $1.startMin }
    }

    private var dayMemos: [Memo] {
        allMemos.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                addButton("+ 备忘/待办") {
                    context.insert(Memo(date: Calendar.current.startOfDay(for: day)))
                    try? context.save()
                }
                addButton("+ 时间块待办") {
                    let plan = PlanEntry(
                        category: categories.first,
                        date: Calendar.current.startOfDay(for: day),
                        startMin: 9 * 60,
                        endMin: 10 * 60
                    )
                    context.insert(plan)
                    try? context.save()
                    expandedPlanID = plan.id
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(dayPlans.filter { !$0.done }) { plan in
                        planRow(plan)
                    }
                    ForEach(dayMemos.filter { !$0.done }) { memo in
                        memoRow(memo)
                    }
                    ForEach(dayPlans.filter(\.done)) { plan in
                        planRow(plan)
                    }
                    ForEach(dayMemos.filter(\.done)) { memo in
                        memoRow(memo)
                    }

                    if dayPlans.isEmpty && dayMemos.isEmpty {
                        Text("这一天没有计划，切换到「计划」视图创建")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 24)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 12)
            }
        }
    }

    private func addButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(Color(.systemGray4))
                )
        }
        .buttonStyle(.plain)
    }

    private func checkbox(done: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(done ? color : Color.clear)
                    .strokeBorder(done ? color : Color(.systemGray3), lineWidth: 1.5)
                    .frame(width: 22, height: 22)
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func minuteToHHMM(_ minute: Int) -> String {
        String(format: "%02d:%02d", (minute / 60) % 24, minute % 60)
    }

    private func planRow(_ plan: PlanEntry) -> some View {
        let color = Color(hex: plan.category?.colorHex ?? "#8B8F97")
        let title = plan.todo.isEmpty ? "\(plan.category?.name ?? "未分类")（未填写待办）" : plan.todo
        let isExpanded = expandedPlanID == plan.id

        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                checkbox(done: plan.done, color: color) {
                    plan.done.toggle()
                    try? context.save()
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        expandedPlanID = isExpanded ? nil : plan.id
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 7, height: 7)
                        Text("\(minuteToHHMM(plan.startMin))–\(minuteToHHMM(plan.endMin))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(title)
                            .font(.caption)
                            .strikethrough(plan.done)
                            .foregroundStyle(plan.done ? .secondary : .primary)
                            .lineLimit(1)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color(.systemGray6))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(isExpanded ? color : .clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                PlanEditorForm(plan: plan) {
                    expandedPlanID = nil
                    context.delete(plan)
                    try? context.save()
                }
                .padding(.leading, 30)
            }
        }
    }

    private func memoRow(_ memo: Memo) -> some View {
        HStack(spacing: 8) {
            checkbox(done: memo.done, color: Color(.systemGray)) {
                memo.done.toggle()
                try? context.save()
            }
            HStack(spacing: 6) {
                Circle().fill(Color(.systemGray3)).frame(width: 7, height: 7)
                TextField("备忘/待办…", text: Binding(
                    get: { memo.text },
                    set: { memo.text = $0; try? context.save() }
                ))
                .font(.caption)
                .strikethrough(memo.done)
                Button {
                    context.delete(memo)
                    try? context.save()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(.systemGray6))
            )
        }
    }
}
