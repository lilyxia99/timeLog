import SwiftUI

struct ColorPickerGrid: View {
    let selected: String
    /// Swatches to offer. Text-on-block colours need white/black/greys, which
    /// the category fill palette deliberately doesn't contain.
    let swatches: [String]
    let onPick: (String) -> Void
    @State private var wheelColor: Color

    /// Readable ink colours for text drawn inside a coloured block.
    static let textPalette: [String] = [
        "#FFFFFF", "#000000", "#333333", "#666666", "#999999",
        "#FFF6C2", "#FFD8D8", "#D8ECFF", "#D8FFE4", "#F0D8FF"
    ]

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    init(
        selected: String,
        swatches: [String] = CategoryOrdering.palette,
        onPick: @escaping (String) -> Void
    ) {
        self.selected = selected
        self.swatches = swatches
        self.onPick = onPick
        _wheelColor = State(initialValue: Color(hex: selected))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ColorPicker("自定义颜色", selection: $wheelColor, supportsOpacity: false)
                .onChange(of: wheelColor) { _, newColor in
                    onPick(newColor.hexString())
                }

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(swatches, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(Color(.systemGray3), lineWidth: 0.5))
                        .overlay(
                            Circle().strokeBorder(Color.accentColor, lineWidth: selected == hex ? 3 : 0)
                        )
                        .onTapGesture {
                            wheelColor = Color(hex: hex)
                            onPick(hex)
                        }
                }
            }
        }
    }
}
