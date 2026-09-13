import Foundation
import SwiftData

/// Fetches subscribed calendars and merges their events into `SubscribedTodo`.
enum CalendarSubscriptionService {
    /// Result of reconciling a feed against what is already stored.
    struct MergePlan: Equatable {
        var inserted: [ICSEvent] = []
        /// Existing rows whose title/time changed in the feed.
        var updated: [(existingID: UUID, event: ICSEvent)] = []
        /// Rows no longer present in the feed.
        var removedIDs: [UUID] = []

        static func == (lhs: MergePlan, rhs: MergePlan) -> Bool {
            lhs.inserted == rhs.inserted
                && lhs.removedIDs == rhs.removedIDs
                && lhs.updated.map(\.existingID) == rhs.updated.map(\.existingID)
                && lhs.updated.map(\.event) == rhs.updated.map(\.event)
        }
    }

    /// Identity of a stored row, as far as merging is concerned.
    struct StoredKey: Hashable {
        let id: UUID
        let uid: String
        let recurrenceID: String
        let dayKey: Int
        let title: String
        let startMin: Int
        let endMin: Int

        init(
            id: UUID,
            uid: String,
            recurrenceID: String = "",
            dayKey: Int,
            title: String,
            startMin: Int,
            endMin: Int
        ) {
            self.id = id
            self.uid = uid
            self.recurrenceID = recurrenceID
            self.dayKey = dayKey
            self.title = title
            self.startMin = startMin
            self.endMin = endMin
        }
    }

    /// How far around today a subscription is materialised. Recurring rules can
    /// be endless, so occurrences are only created inside this window.
    static let pastWindowDays = 60
    static let futureWindowDays = 180

    static func window(around now: Date = .now, calendar: Calendar = .current) -> ClosedRange<Date> {
        let start = calendar.date(byAdding: .day, value: -pastWindowDays, to: now) ?? now
        let end = calendar.date(byAdding: .day, value: futureWindowDays, to: now) ?? now
        return start...end
    }

    /// Turns parsed events into one entry per occurrence.
    ///
    /// A feed may deliver a repeating event either pre-expanded (one VEVENT per
    /// date) or as a single VEVENT carrying an RRULE. Expanding here means both
    /// shapes end up as the same list of dated todos — previously the RRULE
    /// form showed up exactly once, so anything repeating looked missing.
    static func expand(
        _ events: [ICSEvent],
        window: ClosedRange<Date>,
        calendar: Calendar = .current
    ) -> [ICSEvent] {
        let uidCounts = Dictionary(grouping: events, by: \.uid).mapValues(\.count)
        return events.flatMap { event -> [ICSEvent] in
            let starts = ICSRecurrence.occurrences(of: event, window: window, calendar: calendar)
            let duration = event.end.map { $0.timeIntervalSince(event.start) }
            // Pre-expanded feeds generally omit RRULE but keep the same UID
            // for each occurrence. Treat that UID as the series identity too.
            let recurrenceID = event.recurrenceID
                ?? ((event.rrule != nil || (uidCounts[event.uid] ?? 0) > 1) ? event.uid : nil)
            return starts.map { start in
                ICSEvent(
                    // The UID stays shared across occurrences; the day is what
                    // distinguishes them, exactly as for a pre-expanded feed.
                    uid: event.uid,
                    summary: event.summary,
                    start: start,
                    end: duration.map { start.addingTimeInterval($0) },
                    isAllDay: event.isAllDay,
                    recurrenceID: recurrenceID
                )
            }
        }
    }

    /// Normalizes a user-entered address. `webcal://` is the scheme calendar
    /// apps hand out; it is plain HTTPS underneath.
    static func normalizedURL(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.lowercased().hasPrefix("webcal://") {
            text = "https://" + text.dropFirst("webcal://".count)
        } else if !text.lowercased().hasPrefix("http://"), !text.lowercased().hasPrefix("https://") {
            text = "https://" + text
        }
        guard let url = URL(string: text), url.host != nil else { return nil }
        return url
    }

    /// Pure reconciliation: decides what to insert, update and delete so that
    /// stored rows match `events`, matching on (uid, day).
    static func merge(
        events: [ICSEvent],
        stored: [StoredKey],
        calendar: Calendar = .current
    ) -> MergePlan {
        var plan = MergePlan()
        var remaining = Dictionary(
            stored.map { (Pair(uid: $0.uid, dayKey: $0.dayKey), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for event in events {
            let dayKey = PlanCompletion.dayKey(for: event.start, calendar: calendar)
            let key = Pair(uid: event.uid, dayKey: dayKey)
            guard let existing = remaining.removeValue(forKey: key) else {
                plan.inserted.append(event)
                continue
            }
            let (startMin, endMin) = minutes(for: event, calendar: calendar)
            let recurrenceID = event.recurrenceID ?? ""
            if existing.title != event.summary
                || existing.startMin != startMin
                || existing.endMin != endMin
                || existing.recurrenceID != recurrenceID {
                plan.updated.append((existing.id, event))
            }
        }
        plan.removedIDs = remaining.values.map(\.id).sorted { $0.uuidString < $1.uuidString }
        return plan
    }

    /// Minute-of-day span for an event. All-day events fill the whole day.
    static func minutes(for event: ICSEvent, calendar: Calendar = .current) -> (startMin: Int, endMin: Int) {
        guard !event.isAllDay else { return (0, 1440) }
        let dayStart = calendar.startOfDay(for: event.start)
        let start = max(0, min(1440, Int(event.start.timeIntervalSince(dayStart) / 60)))
        let rawEnd = event.end.map { Int($0.timeIntervalSince(dayStart) / 60) } ?? (start + 60)
        let end = max(start + 1, min(1440, rawEnd))
        return (start, end)
    }

    private struct Pair: Hashable {
        let uid: String
        let dayKey: Int
    }

    // MARK: - Networking + persistence

    enum SyncError: LocalizedError {
        case badURL
        case http(Int)

        var errorDescription: String? {
            switch self {
            case .badURL: return "网址无法识别"
            case .http(let code): return "服务器返回 \(code)"
            }
        }
    }

    /// Downloads one subscription and applies it to the store.
    @MainActor
    static func sync(
        _ subscription: CalendarSubscription,
        in context: ModelContext,
        session: URLSession = .shared,
        calendar: Calendar = .current
    ) async {
        if subscription.source == "outlook" {
            await OutlookCalendarService.sync(subscription, in: context, calendar: calendar)
            return
        }
        if subscription.source == NotionCalendarService.source {
            await NotionCalendarService.sync(subscription, in: context)
            return
        }
        // EventKit is only available to the main app, where the user grants
        // calendar access. The app invokes DeviceCalendarService separately;
        // widgets must not prompt for or read device calendars.
        if subscription.source == "device" { return }
        guard let url = normalizedURL(subscription.url) else {
            subscription.lastError = SyncError.badURL.localizedDescription
            try? context.save()
            return
        }

        do {
            let (data, response) = try await session.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw SyncError.http(http.statusCode)
            }
            let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
            let parsed = ICSParser.parse(text, calendar: calendar)
            let events = expand(parsed, window: window(calendar: calendar), calendar: calendar)

            apply(events: events, to: subscription, in: context, calendar: calendar)
            subscription.lastFetched = .now
            subscription.lastError = nil
            try? context.save()
            AppGroup.markDataChanged()
        } catch {
            subscription.lastError = error.localizedDescription
            try? context.save()
        }
    }

    /// Applies a parsed feed to the store, preserving local completion state.
    @MainActor
    static func apply(
        events: [ICSEvent],
        to subscription: CalendarSubscription,
        in context: ModelContext,
        calendar: Calendar = .current
    ) {
        let all = (try? context.fetch(FetchDescriptor<SubscribedTodo>())) ?? []
        let mine = all.filter { $0.subscriptionID == subscription.id }
        let byID = Dictionary(mine.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var categoryByRecurringSeries: [String: Category] = [:]
        for row in mine where !row.recurrenceID.isEmpty {
            if let category = row.category, categoryByRecurringSeries[row.recurrenceID] == nil {
                categoryByRecurringSeries[row.recurrenceID] = category
            }
        }

        let plan = merge(
            events: events,
            stored: mine.map {
                StoredKey(
                    id: $0.id, uid: $0.uid, recurrenceID: $0.recurrenceID,
                    dayKey: $0.dayKey, title: $0.title,
                    startMin: $0.startMin, endMin: $0.endMin
                )
            },
            calendar: calendar
        )

        for event in plan.inserted {
            let span = minutes(for: event, calendar: calendar)
            let row = SubscribedTodo(
                uid: event.uid,
                subscriptionID: subscription.id,
                title: event.summary,
                date: event.start,
                startMin: span.startMin,
                endMin: span.endMin,
                isAllDay: event.isAllDay,
                location: event.location,
                notes: event.notes,
                url: event.url,
                calendar: calendar
            )
            row.recurrenceID = event.recurrenceID ?? ""
            if let category = categoryByRecurringSeries[row.recurrenceID] {
                row.category = category
            }
            context.insert(row)
        }
        for change in plan.updated {
            guard let row = byID[change.existingID] else { continue }
            let span = minutes(for: change.event, calendar: calendar)
            // Title and times follow the feed; done/completedAt are ours.
            row.title = change.event.summary
            row.startMin = span.startMin
            row.endMin = span.endMin
            row.recurrenceID = change.event.recurrenceID ?? ""
            if row.category == nil, let category = categoryByRecurringSeries[row.recurrenceID] {
                row.category = category
            }
            row.isAllDay = change.event.isAllDay
            row.location = change.event.location
            row.notes = change.event.notes
            row.url = change.event.url
        }
        for id in plan.removedIDs {
            if let row = byID[id] { context.delete(row) }
        }
        try? context.save()
    }

    /// Syncs every enabled subscription.
    @MainActor
    static func syncAll(in context: ModelContext, session: URLSession = .shared) async {
        let subscriptions = ((try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? [])
            .filter(\.enabled)
        for subscription in subscriptions {
            await sync(subscription, in: context, session: session)
        }
    }

    /// System-calendar subscriptions use EventKit and do not need a network
    /// background task. Only web, Outlook, and Notion subscriptions justify
    /// asking iOS to wake the app while it is not in use.
    @MainActor
    static func hasEnabledNetworkSubscription(in context: ModelContext) -> Bool {
        let subscriptions = (try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? []
        return subscriptions.contains { $0.enabled && $0.source != "device" }
    }

    /// Launch should use the already-persisted calendar mirror when it is
    /// fresh. Re-parsing several feeds and materialising a 240-day window on
    /// every foreground launch is expensive enough to make the app warm even
    /// while the user is just viewing today's timeline. Explicit refreshes
    /// continue to call `syncAll` and therefore remain immediate.
    @MainActor
    static func syncStaleSubscriptions(
        in context: ModelContext,
        minimumRefreshInterval: TimeInterval,
        now: Date = .now,
        session: URLSession = .shared
    ) async {
        let subscriptions = ((try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? [])
            .filter { subscription in
                guard subscription.enabled else { return false }
                guard let lastFetched = subscription.lastFetched else { return true }
                return now.timeIntervalSince(lastFetched) >= minimumRefreshInterval
            }
        for subscription in subscriptions {
            await sync(subscription, in: context, session: session)
        }
    }
}
