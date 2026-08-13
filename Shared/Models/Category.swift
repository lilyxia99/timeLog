import SwiftData
import Foundation

@Model
final class Category {
    @Attribute(.unique) var id: UUID
    var name: String
    var colorHex: String
    /// Colour of the text drawn *on* a block of this category. Optional in the
    /// store so existing categories migrate; white is what every block used
    /// before this was configurable.
    var textColorHex: String = "#FFFFFF"
    var sortOrder: Int

    init(
        id: UUID = UUID(),
        name: String,
        colorHex: String,
        textColorHex: String = "#FFFFFF",
        sortOrder: Int
    ) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.textColorHex = textColorHex
        self.sortOrder = sortOrder
    }
}
