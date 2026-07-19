import SwiftData
import Foundation

@Model
final class TimeEntry {
    @Attribute(.unique) var id: UUID
    var category: Category?
    var startTs: Date
    var endTs: Date?
    var notes: String

    init(id: UUID = UUID(), category: Category?, startTs: Date, endTs: Date? = nil, notes: String = "") {
        self.id = id
        self.category = category
        self.startTs = startTs
        self.endTs = endTs
        self.notes = notes
    }

    var isRunning: Bool { endTs == nil }
}
