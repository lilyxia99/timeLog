import SwiftUI

/// Bottom sheet for choosing a category, showing **every** category as a
/// full-color chip.
///
/// Replaces `confirmationDialog`, which renders plain text rows, gives no way
/// to show each category's color, and quietly truncates once the list grows.
struct CategoryPickerSheet: View {
    let title: String
    let categories: [Category]
    let onPick: (Category) -> Void
    let onCancel: () -> Void

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.subheadline.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal)
                .padding(.top, 18)
                .padding(.bottom, 10)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(categories) { category in
                        Button {
                            onPick(category)
                        } label: {
                            HStack(spacing: 7) {
                                Circle()
                                    .fill(.white.opacity(0.9))
                                    .frame(width: 8, height: 8)
                                Text(category.name)
                                    .font(.subheadline.bold())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity)
                            .background(Color(hex: category.colorHex))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }

            Button {
                onCancel()
            } label: {
                Text("暂不记录（仅停止）")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
            .padding(.bottom, 12)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
