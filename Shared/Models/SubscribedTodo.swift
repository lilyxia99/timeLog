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
    /// `ics` is a public webcal/ICS feed; `outlook` is fetched with the
    /// account owner's delegated Microsoft Graph permission.
    var source: String = "ics"
    /// Graph calendar ID. `default` represents `/me/calendarView`.
    var outlookCalendarID: String?
    /// `EKCalendar.calendarIdentifier` for a locally authorised iPhone
    /// calendar. Kept separate from URLs so no private account data is
    /// exposed in the settings interface.
    var deviceCalendarID: String?
    /// Notion's child data-source identifier. The database URL identifies the
    /// container; queries and row updates use this ID.
    var notionDataSourceID: String?
    var notionTitlePropertyID: String?
    var notionDatePropertyID: String?
    var notionCompletionPropertyID: String?
    /// `checkbox` or `status`.
    var notionCompletionKind: String?
    /// The selected completed status option's stable ID (status only).
    var notionCompletedStatusID: String?
    /// Writable Notion number property that receives the total linked actual
    /// duration in minutes. Nil keeps duration entirely local.
    var notionActualDurationPropertyID: String?
    /// JSON encoded Notion query filter selected in Settings.
    var notionFilterJSON: String?
    /// IDs of arbitrary Notion properties selected for the local detail page.
    /// Comma-joined keeps the migration shape simple and survives property
    /// renames because Notion property IDs are stable.
    var notionDetailPropertyIDsRaw: String = ""
    /// Colour its events are drawn in. Defaults to the old shared blue, so
    /// existing subscriptions look exactly as they did.
    var colorHex: String = "#5B7FBF"

    init(
        id: UUID = UUID(),
        url: String,
        title: String = "订阅日历",
        enabled: Bool = true,
        lastFetched: Date? = nil,
        lastError: String? = nil,
        source: String = "ics",
        outlookCalendarID: String? = nil,
        deviceCalendarID: String? = nil,
        notionDataSourceID: String? = nil,
        notionTitlePropertyID: String? = nil,
        notionDatePropertyID: String? = nil,
        notionCompletionPropertyID: String? = nil,
        notionCompletionKind: String? = nil,
        notionCompletedStatusID: String? = nil,
        notionActualDurationPropertyID: String? = nil,
        notionFilterJSON: String? = nil,
        notionDetailPropertyIDs: [String] = []
    ) {
        self.id = id
        self.url = url
        self.title = title
        self.enabled = enabled
        self.lastFetched = lastFetched
        self.lastError = lastError
        self.source = source
        self.outlookCalendarID = outlookCalendarID
        self.deviceCalendarID = deviceCalendarID
        self.notionDataSourceID = notionDataSourceID
        self.notionTitlePropertyID = notionTitlePropertyID
        self.notionDatePropertyID = notionDatePropertyID
        self.notionCompletionPropertyID = notionCompletionPropertyID
        self.notionCompletionKind = notionCompletionKind
        self.notionCompletedStatusID = notionCompletedStatusID
        self.notionActualDurationPropertyID = notionActualDurationPropertyID
        self.notionFilterJSON = notionFilterJSON
        self.notionDetailPropertyIDsRaw = Self.encodePropertyIDs(notionDetailPropertyIDs)
    }

    var notionDetailPropertyIDs: [String] {
        get { notionDetailPropertyIDsRaw.split(separator: ",").map(String.init) }
        set { notionDetailPropertyIDsRaw = Self.encodePropertyIDs(newValue) }
    }

    private static func encodePropertyIDs(_ ids: [String]) -> String {
        var seen = Set<String>()
        return ids.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ",")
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
    /// A private TimeLog category. It is intentionally never written back to
    /// Notion or the source calendar.
    var category: Category?
    /// Feed's VEVENT UID, used together with `dayKey` to match on refresh.
    var uid: String
    /// Non-empty only for a recurring system-calendar series. This identifies
    /// its individual future occurrences as one item in the all-todos list.
    var recurrenceID: String = ""
    var subscriptionID: UUID
    var title: String
    var date: Date
    var dayKey: Int
    var startMin: Int
    var endMin: Int
    /// Original end of a multi-day subscription event. Nil means the event
    /// ends on `date`; date-only and multi-day Notion rows use this so they
    /// can be offered from every day they cover.
    var endDate: Date?
    var isAllDay: Bool
    var done: Bool
    var completedAt: Date?
    /// A local display preference. Feed refreshes must preserve it, just like
    /// completion state, so hidden events remain available in the todo list.
    var showsInPlan: Bool = true
    /// Feed-owned detail, shown on the event's own page. Refreshed from the
    /// feed each time, unlike `done`/`showsInPlan`.
    var location: String = ""
    var notes: String = ""
    var url: String = ""
    /// Stable Notion page ID. Empty for ICS, Outlook, and device calendars.
    var remotePageID: String = ""
    /// A Notion date change has been made locally and is being written back in
    /// the background. A refresh must not briefly replace the user's drag with
    /// the old remote date while that write is still in flight.
    var isNotionDateUpdatePending: Bool = false
    /// Kept until a later Notion fetch echoes the same date range. This closes
    /// the small gap after PATCH succeeds but before Notion's query endpoint
    /// has caught up with the new value.
    var notionDateChangeAt: Date?
    /// JSON array of selected Notion property values, refreshed along with the
    /// page. It is display-only and deliberately never pushed back to Notion.
    var notionDetailValuesJSON: String = ""

    init(
        id: UUID = UUID(),
        uid: String,
        subscriptionID: UUID,
        title: String,
        date: Date,
        startMin: Int,
        endMin: Int,
        endDate: Date? = nil,
        isAllDay: Bool,
        done: Bool = false,
        completedAt: Date? = nil,
        showsInPlan: Bool = true,
        location: String = "",
        notes: String = "",
        url: String = "",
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
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.done = done
        self.completedAt = completedAt
        self.showsInPlan = showsInPlan
        self.location = location
        self.notes = notes
        self.url = url
    }

    func setDone(_ isDone: Bool, at now: Date = .now) {
        done = isDone
        completedAt = isDone ? now : nil
    }
}

struct NotionDetailPropertyValue: Codable, Hashable, Identifiable {
    let id: String
    let name: String
    let value: String
}

extension SubscribedTodo {
    var notionDetailValues: [NotionDetailPropertyValue] {
        get {
            guard let data = notionDetailValuesJSON.data(using: .utf8) else { return [] }
            return (try? JSONDecoder().decode([NotionDetailPropertyValue].self, from: data)) ?? []
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else {
                notionDetailValuesJSON = ""
                return
            }
            notionDetailValuesJSON = String(data: data, encoding: .utf8) ?? ""
        }
    }
}
