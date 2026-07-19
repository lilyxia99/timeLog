import SwiftUI

struct CategoryRowView: View {
    @Bindable var category: Category
    let isFirst: Bool
    let isLast: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void

    @State private var pickerOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(spacing: 2) {
                    Button(action: onMoveUp) { Image(systemName: "chevron.up") }
                        .disabled(isFirst)
                    Button(action: onMoveDown) { Image(systemName: "chevron.down") }
                        .disabled(isLast)
                }
                .font(.caption)

                TextField("分类名称", text: $category.name)
                    .textFieldStyle(.roundedBorder)

                Circle()
                    .fill(Color(hex: category.colorHex))
                    .frame(width: 24, height: 24)
                    .onTapGesture { pickerOpen.toggle() }

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                }
            }
            if pickerOpen {
                ColorPickerGrid(selected: category.colorHex) { hex in
                    category.colorHex = hex
                    pickerOpen = false
                }
            }
        }
        .padding(.vertical, 4)
    }
}
