import EventKit
import SwiftData

/// Mirrors only the calendars explicitly selected by the user into TimeLog.
/// Outlook accounts are not consistently labelled as Exchange by iOS, so the
/// picker shows every available calendar instead of guessing from its source.
@MainActor
enum DeviceCalendarService {
    struct CalendarChoice: Identifiable, Hashable {
        let id: String
        let title: String
        let sourceTitle: String
    }

    enum SyncError: LocalizedError {
        case denied
        case calendarUnavailable

        var errorDescription: String? {
            switch self {
            case .denied: return "未获准读取 iPhone 日历"
            case .calendarUnavailable: return "这个系统日历已不可用"
            }
        }
    }

    static func requestAccess() async throws {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToEvents()
        guard granted else { throw SyncError.denied }
    }

    static func availableCalendars() -> [CalendarChoice] {
        let store = EKEventStore()
        return store.calendars(for: .event)
            .map {
                CalendarChoice(
                    id: $0.calendarIdentifier,
                    title: $0.title,
                    sourceTitle: $0.source.title
                )
            }
            .sorted { ($0.sourceTitle, $0.title) < ($1.sourceTitle, $1.title) }
    }

    static func syncAll(in context: ModelContext, calendar: Calendar = .current) async {
        let subscriptions = ((try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? [])
            .filter { $0.source == "device" && $0.enabled }
        for subscription in subscriptions {
            await sync(subscription, in: context, calendar: calendar)
        }
    }

    /// The EventKit query has the same 240-day materialisation window as ICS
    /// feeds. Use it automatically only when the locally mirrored calendar is
    /// stale; Settings and the Plan screen still use `syncAll` when the user
    /// explicitly asks for a refresh.
    static func syncStaleSubscriptions(
        in context: ModelContext,
        minimumRefreshInterval: TimeInterval,
        now: Date = .now,
        calendar: Calendar = .current
    ) async {
        let subscriptions = ((try? context.fetch(FetchDescriptor<CalendarSubscription>())) ?? [])
            .filter { subscription in
                guard subscription.source == "device", subscription.enabled else { return false }
                guard let lastFetched = subscription.lastFetched else { return true }
                return now.timeIntervalSince(lastFetched) >= minimumRefreshInterval
            }
        for subscription in subscriptions {
            await sync(subscription, in: context, calendar: calendar)
        }
    }

    static func sync(
        _ subscription: CalendarSubscription,
        in context: ModelContext,
        calendar: Calendar = .current
    ) async {
        guard let identifier = subscription.deviceCalendarID else {
            subscription.lastError = SyncError.calendarUnavailable.localizedDescription
            try? context.save()
            return
        }
        let store = EKEventStore()
        guard let sourceCalendar = store.calendar(withIdentifier: identifier) else {
            subscription.lastError = SyncError.calendarUnavailable.localizedDescription
            try? context.save()
            return
        }
        do {
            let range = CalendarSubscriptionService.window(calendar: calendar)
            let predicate = store.predicateForEvents(withStart: range.lowerBound, end: range.upperBound, calendars: [sourceCalendar])
            let events = store.events(matching: predicate).map { event in
                ICSEvent(
                    uid: "eventkit:\(identifier):\(event.eventIdentifier)",
                    summary: event.title?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? "无标题日程",
                    start: event.startDate,
                    end: event.endDate,
                    isAllDay: event.isAllDay,
                    recurrenceID: (event.recurrenceRules?.isEmpty == false)
                        ? "eventkit:\(identifier):\(event.calendarItemIdentifier)"
                        : nil,
                    location: event.location ?? "",
                    notes: event.notes ?? "",
                    url: event.url?.absoluteString ?? ""
                )
            }
            CalendarSubscriptionService.apply(events: events, to: subscription, in: context, calendar: calendar)
            subscription.lastFetched = .now
            subscription.lastError = nil
            try? context.save()
            AppGroup.markDataChanged()
        } catch {
            subscription.lastError = error.localizedDescription
            try? context.save()
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
