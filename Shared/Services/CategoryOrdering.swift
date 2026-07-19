import Foundation

enum CategoryOrdering {
    static let palette: [String] = DefaultCategorySeed.items.map(\.colorHex)

    static func moveUp(_ id: UUID, in categories: [Category]) {
        let sorted = categories.sorted { $0.sortOrder < $1.sortOrder }
        guard let index = sorted.firstIndex(where: { $0.id == id }), index > 0 else { return }
        swapOrders(sorted[index], sorted[index - 1])
    }

    static func moveDown(_ id: UUID, in categories: [Category]) {
        let sorted = categories.sorted { $0.sortOrder < $1.sortOrder }
        guard let index = sorted.firstIndex(where: { $0.id == id }), index < sorted.count - 1 else { return }
        swapOrders(sorted[index], sorted[index + 1])
    }

    static func nextPaletteColor(existingCount: Int) -> String {
        palette[existingCount % palette.count]
    }

    private static func swapOrders(_ a: Category, _ b: Category) {
        let tmp = a.sortOrder
        a.sortOrder = b.sortOrder
        b.sortOrder = tmp
    }
}
