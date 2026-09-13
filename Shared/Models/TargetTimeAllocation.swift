import Foundation
import SwiftData

/// A reusable part of the 24-hour target-time wheel. It is deliberately not
/// tied to a date: this is the user's intended daily allocation, rather than
/// a plan occurrence for one specific day.
@Model
final class TargetTimeAllocation {
    @Attribute(.unique) var id: UUID
    /// Stored as a plain id so deleting a category cannot leave a dangling
    /// SwiftData relationship. A deleted category simply becomes unassigned.
    var categoryID: UUID
    var startMin: Int
    var endMin: Int

    init(
        id: UUID = UUID(),
        categoryID: UUID,
        startMin: Int,
        endMin: Int
    ) {
        self.id = id
        self.categoryID = categoryID
        self.startMin = startMin
        self.endMin = endMin
    }
}
