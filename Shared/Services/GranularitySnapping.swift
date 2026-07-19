import Foundation

enum GranularitySnapping {
    static func snap(minute: Int, granularity: Int) -> Int {
        let clamped = max(0, min(1440, minute))
        let snapped = Int((Double(clamped) / Double(granularity)).rounded()) * granularity
        return max(0, min(1440, snapped))
    }
}
