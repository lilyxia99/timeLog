import Foundation
import SwiftData

enum DailySummaryKind: String, CaseIterable, Codable {
    case morning
    case evening

    var title: String {
        switch self {
        case .morning: return "早上总结"
        case .evening: return "夜间总结"
        }
    }

    var prompt: String {
        switch self {
        case .morning: return "写下今天早上的想法…"
        case .evening: return "写下今天晚上的总结…"
        }
    }

    var symbol: String {
        switch self {
        case .morning: return "sun.max.fill"
        case .evening: return "moon.stars.fill"
        }
    }
}

@Model
final class DailySummary {
    @Attribute(.unique) var id: UUID
    var date: Date
    var kindRaw: String
    var text: String

    init(id: UUID = UUID(), date: Date, kind: DailySummaryKind, text: String = "") {
        self.id = id
        self.date = Calendar.current.startOfDay(for: date)
        self.kindRaw = kind.rawValue
        self.text = text
    }

    var kind: DailySummaryKind {
        get { DailySummaryKind(rawValue: kindRaw) ?? .morning }
        set { kindRaw = newValue.rawValue }
    }
}
