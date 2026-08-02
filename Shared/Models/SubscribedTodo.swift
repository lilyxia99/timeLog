import Foundation
import SwiftData

/// A calendar the user subscribed to by URL. Read-only: the feed is the source
/// of truth for titles and times, while completion lives entirely on device.
@Model
final class CalendarSubscription {
    @Attribute(.unique) var id: UUID
    var url: String
    var title: String
    var enabled: Bool
    var lastFetched: Date?
    var lastError: String?

    init(
        id: UUID = UUID(),
        url: String,
        title: String = "订阅日历",
        enabled: Bool = true,
        lastFetched: Date? = nil,
        lastError: String? = nil
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.enabled = enabled
        self.lastFetched = lastFetched
        self.lastError = lastError
    }
}

/// One event pulled from a subscribed calendar, shown alongside plans and
/// memos as a todo.
///
/// `done`/`completedAt` are ours, not the feed's, and are deliberately
/// preserved across refreshes — re-fetching a calendar must never un-tick
/// something the user already finished.
@Model
final class SubscribedTodo {
    @Attribute(.unique) var id: UUID
    /// Feed's VEVENT UID, used together with `dayKey` to match on refresh.
    var uid: String
    var subscriptionID: UUID
    var title: String
    var date: Date
    var dayKey: Int
    var startMin: Int
    var endMin: Int
    var isAllDay: Bool
    var done: Bool
    var completedAt: Date?

    init(
        id: UUID = UUID(),
        uid: String,
        subscriptionID: UUID,
        title: String,
        date: Date,
        startMin: Int,
        endMin: Int,
        isAllDay: Bool,
        done: Bool = false,
        completedAt: Date? = nil,
        calendar: Calendar = .current
    ) {
        self.id = id
        self.uid = uid
        self.subscriptionID = subscriptionID
        self.title = title
        self.date = calendar.startOfDay(for: date)
        self.dayKey = PlanCompletion.dayKey(for: date, calendar: calendar)
        self.startMin = startMin
        self.endMin = endMin
        self.isAllDay = isAllDay
        self.done = done
        self.completedAt = completedAt
    }

    func setDone(_ isDone: Bool, at now: Date = .now) {
        done = isDone
        completedAt = isDone ? now : nil
    }
}
