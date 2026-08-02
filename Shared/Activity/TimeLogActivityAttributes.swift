import ActivityKit
import Foundation

struct TimeLogActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var categoryId: UUID
        var categoryName: String
        var categoryColorHex: String
        var startTs: Date
        var remainingMs: Double
        /// Absolute deadline keeps the countdown stable across system redraws.
        var remainingEndTs: Date?
    }
}
