import SwiftUI
import SwiftData

/// Editor for a plan entry: time range, repeat rule (with per-type options), notes, delete.
/// Used both inline (todo list expansion) and inside a sheet (overlay block tap).
struct PlanEditorForm: View {
    @Bindable var plan: PlanEntry
    @Environment(\.modelContext) private var context
    let onDelete: () -> Void

    private static let weekdayNames = ["一", "二", "三", "四", "五", "六", "日"]
    private static let nthOptions: [(Int, String)] = [(1, "第1个"), (2, "第2个"), (3, "第3个"), (4, "第4个"), (5, "第5个"), (-1, "最后一个")]

    private var repeatType: PlanRepeatType {
        PlanRepeatType(rawValue: plan.repeatType) ?? .none
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(plan.category?.name ?? "未分类")
                    .font(.subheadline.bold())
                Text(TimeFormatting.fmtDur(Double(plan.endMin - plan.startMin) * 60_000))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.caption)
                }
            }

            HStack {
                DatePicker("", selection: minuteBinding(\.startMin), displayedComponents: [.hourAndMinute])
                    .labelsHidden()
                Text("–").foregroundStyle(.secondary)
                DatePicker("", selection: minuteBinding(\.endMin), displayedComponents: [.hourAndMinute])
                    .labelsHidden()
                Spacer()
            }

            Text("重复").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Picker("重复", selection: Binding(
                    get: { repeatType },
                    set: { plan.repeatType = $0.rawValue; try? context.save() }
                )) {
                    ForEach(PlanRepeatType.allCases, id: \.self) { type in
                        Text(type.label).tag(type)
                    }
                }
                .pickerStyle(.menu)

                switch repeatType {
                case .everyN:
                    HStack(spacing: 6) {
                        Button { plan.everyN = max(1, plan.everyN - 1); try? context.save() } label: {
                            Image(systemName: "minus.circle")
                        }
                        Text("每 \(plan.everyN) 天").font(.caption)
                        Button { plan.everyN += 1; try? context.save() } label: {
                            Image(systemName: "plus.circle")
                        }
                    }
                    .buttonStyle(.plain)
                default:
                    EmptyView()
                }
            }

            switch repeatType {
            case .weekly:
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { index in
                        let isOn = plan.weekdayMask & (1 << index) != 0
                        Button {
                            plan.weekdayMask ^= (1 << index)
                            try? context.save()
                        } label: {
                            Text(Self.weekdayNames[index])
                                .font(.caption2)
                                .frame(width: 26, height: 26)
                                .background(isOn ? Color.accentColor : Color(.systemGray5))
                                .foregroundStyle(isOn ? .white : .primary)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .monthlyDate:
                Picker("日期", selection: Binding(
                    get: { plan.monthlyDay },
                    set: { plan.monthlyDay = $0; try? context.save() }
                )) {
                    ForEach(1...31, id: \.self) { d in Text("\(d)日").tag(d) }
                }
                .pickerStyle(.menu)
            case .monthlyWeekday:
                HStack(spacing: 8) {
                    Picker("第几个", selection: Binding(
                        get: { plan.monthlyNth },
                        set: { plan.monthlyNth = $0; try? context.save() }
                    )) {
                        ForEach(Self.nthOptions, id: \.0) { value, label in Text(label).tag(value) }
                    }
                    .pickerStyle(.menu)
                    Picker("周几", selection: Binding(
                        get: { plan.monthlyWeekday },
                        set: { plan.monthlyWeekday = $0; try? context.save() }
                    )) {
                        ForEach(1...7, id: \.self) { wd in Text("周\(Self.weekdayNames[wd - 1])").tag(wd) }
                    }
                    .pickerStyle(.menu)
                }
            default:
                EmptyView()
            }

            TextField("添加备注/待办事项…自动保存", text: Binding(
                get: { plan.todo },
                set: { plan.todo = $0; try? context.save() }
            ))
            .font(.caption)
            .padding(8)
            .background(Color(.systemGray6))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(.systemGray6).opacity(0.6))
        )
    }

    private func minuteBinding(_ keyPath: ReferenceWritableKeyPath<PlanEntry, Int>) -> Binding<Date> {
        Binding(
            get: {
                Calendar.current.startOfDay(for: .now)
                    .addingTimeInterval(Double(plan[keyPath: keyPath]) * 60)
            },
            set: { newDate in
                let c = Calendar.current.dateComponents([.hour, .minute], from: newDate)
                plan[keyPath: keyPath] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
                try? context.save()
            }
        )
    }
}
