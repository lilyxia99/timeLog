import SwiftUI

struct ConfirmOverwriteSheet: View {
    let categoryName: String
    let rangeText: String
    let itemDescriptions: [String]
    let onCancel: () -> Void
    let onOverwrite: () -> Void
    let onFillGapsOnly: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("将记录为「\(categoryName)」 \(rangeText)，以下 \(itemDescriptions.count) 项已有记录与之重叠：")
                    .font(.subheadline)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(itemDescriptions.enumerated()), id: \.offset) { _, text in
                        Text("· \(text)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                VStack(spacing: 8) {
                    Button(action: onOverwrite) {
                        Text("覆盖重叠部分").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)

                    Button(action: onFillGapsOnly) {
                        Text("仅记录空白位置").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    Button(role: .cancel, action: onCancel) {
                        Text("取消").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding()
            .navigationTitle("时间重叠")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
