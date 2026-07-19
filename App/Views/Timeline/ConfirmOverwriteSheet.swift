import SwiftUI

struct ConfirmOverwriteSheet: View {
    let categoryName: String
    let rangeText: String
    let items: [TimeEntry]
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("将记录为「\(categoryName)」 \(rangeText)，以下记录会被覆盖或裁剪：")
                    .font(.subheadline)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(items) { item in
                        Text("· \(item.category?.name ?? "未分类") \(itemRangeText(item))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                HStack {
                    Button("取消", role: .cancel, action: onCancel)
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("确认修改", action: onConfirm)
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding()
            .navigationTitle("确认修改过去的记录？")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }

    private func itemRangeText(_ entry: TimeEntry) -> String {
        let start = entry.startTs.formatted(.dateTime.hour().minute())
        let end = entry.endTs?.formatted(.dateTime.hour().minute()) ?? "现在"
        return "\(start)–\(end)"
    }
}
