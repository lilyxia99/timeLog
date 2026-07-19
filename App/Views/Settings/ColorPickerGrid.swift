import SwiftUI

struct ColorPickerGrid: View {
    let selected: String
    let onPick: (String) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(CategoryOrdering.palette, id: \.self) { hex in
                Circle()
                    .fill(Color(hex: hex))
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle().strokeBorder(.white, lineWidth: selected == hex ? 2 : 0)
                    )
                    .onTapGesture { onPick(hex) }
            }
        }
    }
}
