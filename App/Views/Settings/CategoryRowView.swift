import SwiftUI

struct CategoryRowView: View {
    @Bindable var category: Category
    let isFirst: Bool
    let isLast: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void
    let onChange: () -> Void

    @State private var pickerOpen = false
    @State private var nameDraft = ""
    @State private var showingDeleteConfirmation = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(spacing: 2) {
                    Button(action: onMoveUp) { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless)
                        .disabled(isFirst)
                    Button(action: onMoveDown) { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless)
                        .disabled(isLast)
                }
                .font(.caption)

                TextField("分类名称", text: $nameDraft)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFocused)
                    .onSubmit {
                        commitName()
                        nameFocused = false
                    }

                Circle()
                    .fill(Color(hex: category.colorHex))
                    .frame(width: 24, height: 24)
                    .onTapGesture { pickerOpen.toggle() }

                Button(role: .destructive) {
                    showingDeleteConfirmation = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
            }
            if pickerOpen {
                ColorPickerGrid(selected: category.colorHex) { hex in
                    category.colorHex = hex
                    pickerOpen = false
                    onChange()
                }
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            nameDraft = category.name
        }
        .onChange(of: nameFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused {
                commitName()
            }
        }
        .onChange(of: category.name) { _, newName in
            if !nameFocused {
                nameDraft = newName
            }
        }
        .confirmationDialog(
            "删除“\(category.name)”？",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("删除分类", role: .destructive, action: onDelete)
            Button("取消", role: .cancel) {}
        } message: {
            Text("历史时间和计划会保留，但会显示为“未分类”。")
        }
    }

    private func commitName() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            nameDraft = category.name
            return
        }
        guard trimmed != category.name else {
            nameDraft = trimmed
            return
        }
        category.name = trimmed
        nameDraft = trimmed
        onChange()
    }
}
