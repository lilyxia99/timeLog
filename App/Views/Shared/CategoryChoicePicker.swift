import SwiftUI

struct CategoryChoicePicker: View {
    let categories: [Category]
    @Binding var selection: Category?
    let onChange: () -> Void
    var showsTitle = true
    /// Set false when an outer container already provides the show/hide
    /// affordance. Keeping this picker's own collapse as well meant two taps
    /// to reach the chips: one to open the container, another on the lone
    /// selected tag to finally reveal the grid.
    var collapsible = true

    @State private var expanded = false

    private var showsChips: Bool { expanded || !collapsible }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsTitle {
                Text("分类")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            // 收起态：只显示当前选中的色彩 tag + 展开箭头
            if collapsible {
                collapsedToggle
            }

            // 展开态：显示全部类型（保持色彩 tag 风格）
            if showsChips {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(categories) { category in
                        chip(category)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
            }
        }
    }

    private var collapsedToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
        } label: {
                HStack(spacing: 6) {
                    if let sel = selection {
                        tag(sel)
                    } else {
                        Text("未分类")
                            .font(.caption2.bold())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(Color(.tertiarySystemGroupedBackground), in: Capsule())
                    }
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(.plain)
    }

    private func tag(_ category: Category) -> some View {
        Text(category.name)
            .font(.caption2.bold())
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background(Color(hex: category.colorHex))
            .clipShape(Capsule())
    }

    private func chip(_ category: Category) -> some View {
        let isSelected = selection?.id == category.id
        return Button {
            selection = category
            onChange()
            withAnimation(.easeInOut(duration: 0.18)) { expanded = false }
        } label: {
            Text(category.name)
                .font(.caption2.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
                .background(Color(hex: category.colorHex).opacity(isSelected ? 1 : 0.48))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
