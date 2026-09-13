import Foundation

/// An RFC 5545 RRULE, reduced to the parts calendars actually publish.
struct ICSRecurrenceRule: Equatable {
    enum Frequency: String, Equatable {
        case daily = "DAILY"
        case weekly = "WEEKLY"
        case monthly = "MONTHLY"
        case yearly = "YEARLY"
    }

    /// `BYDAY` entry: a weekday, optionally with an ordinal (`2MO`, `-1FR`).
    struct Day: Equatable {
        /// 1 = Sunday … 7 = Saturday, matching `Calendar.component(.weekday:)`.
        let weekday: Int
        /// nil = every matching weekday; 2 = second; -1 = last.
        let ordinal: Int?
    }

    var frequency: Frequency
    var interval: Int = 1
    var count: Int?
    var until: Date?
    var byDay: [Day] = []
    var byMonthDay: [Int] = []
    /// RFC 5545 positions applied after the month's candidate days are built.
    /// Apple Calendar commonly exports “the Nth weekday” as
    /// `BYDAY=MO;BYSETPOS=N` instead of the compact `NMO` form.
    var bySetPositions: [Int] = []
}

/// Expands recurring events into their individual occurrences.
///
/// Subscription feeds are inconsistent: Google and Apple usually pre-expand
/// recurring events into separate VEVENTs, but plenty of servers (and any raw
/// `.ics` export) ship a single VEVENT carrying an RRULE. Without expansion
/// those events show up exactly once — which is why a subscribed calendar
/// looked like it was missing everything that repeats.
enum ICSRecurrence {
    /// Hard ceiling on how many occurrences one rule may produce, so a rule
    /// with no COUNT/UNTIL cannot run away.
    static let occurrenceLimit = 400

    // MARK: - Parsing

    static func parse(_ value: String, calendar: Calendar = .current) -> ICSRecurrenceRule? {
        var parts: [String: String] = [:]
        for chunk in value.split(separator: ";") {
            let kv = chunk.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            parts[kv[0].uppercased()] = kv[1]
        }
        guard let raw = parts["FREQ"],
              let frequency = ICSRecurrenceRule.Frequency(rawValue: raw.uppercased())
        else { return nil }

        var rule = ICSRecurrenceRule(frequency: frequency)
        if let interval = parts["INTERVAL"].flatMap(Int.init), interval > 0 {
            rule.interval = interval
        }
        if let count = parts["COUNT"].flatMap(Int.init), count > 0 {
            rule.count = count
        }
        if let until = parts["UNTIL"] {
            rule.until = ICSParser.parseDate(until, params: [:], calendar: calendar)?.date
        }
        if let byDay = parts["BYDAY"] {
            rule.byDay = byDay.split(separator: ",").compactMap { parseDay(String($0)) }
        }
        if let byMonthDay = parts["BYMONTHDAY"] {
            rule.byMonthDay = byMonthDay.split(separator: ",").compactMap { Int($0) }
        }
        if let bySetPos = parts["BYSETPOS"] {
            rule.bySetPositions = bySetPos.split(separator: ",").compactMap { Int($0) }
        }
        return rule
    }

    /// `MO`, `2TU`, `-1FR` → weekday + ordinal.
    static func parseDay(_ token: String) -> ICSRecurrenceRule.Day? {
        let text = token.trimmingCharacters(in: .whitespaces).uppercased()
        guard text.count >= 2 else { return nil }
        let code = String(text.suffix(2))
        guard let weekday = weekdayNumber(code) else { return nil }
        let prefix = String(text.dropLast(2))
        return .init(weekday: weekday, ordinal: prefix.isEmpty ? nil : Int(prefix))
    }

    private static func weekdayNumber(_ code: String) -> Int? {
        switch code {
        case "SU": return 1
        case "MO": return 2
        case "TU": return 3
        case "WE": return 4
        case "TH": return 5
        case "FR": return 6
        case "SA": return 7
        default: return nil
        }
    }

    // MARK: - Expansion

    /// Every start date `event` produces inside `window`.
    ///
    /// A non-recurring event yields just its own start (when it falls inside
    /// the window), so callers can treat both kinds uniformly.
    static func occurrences(
        of event: ICSEvent,
        window: ClosedRange<Date>,
        calendar: Calendar = .current
    ) -> [Date] {
        guard let ruleText = event.rrule,
              let rule = parse(ruleText, calendar: calendar)
        else {
            return window.contains(event.start) ? [event.start] : []
        }

        let excluded = Set(event.exdates.map { calendar.startOfDay(for: $0) })
        var results: [Date] = []
        var emitted = 0
        // Walk the rule's own periods (days/weeks/months/years), collecting the
        // starts each period contributes.
        var periodStart = event.start
        var guardCounter = 0

        while guardCounter < occurrenceLimit * 4 {
            guardCounter += 1
            guard periodStart <= window.upperBound else { break }
            if let until = rule.until, periodStart > until { break }

            for candidate in starts(in: periodStart, event: event, rule: rule, calendar: calendar) {
                guard candidate >= event.start else { continue }
                if let until = rule.until, candidate > until { continue }
                guard !excluded.contains(calendar.startOfDay(for: candidate)) else {
                    // An excluded date still consumes a COUNT slot per RFC 5545.
                    emitted += 1
                    continue
                }
                if let count = rule.count, emitted >= count { break }
                emitted += 1
                if window.contains(candidate) { results.append(candidate) }
                if results.count >= occurrenceLimit { break }
            }

            if let count = rule.count, emitted >= count { break }
            if results.count >= occurrenceLimit { break }
            guard let next = advance(periodStart, by: rule, calendar: calendar) else { break }
            periodStart = next
        }
        return results.sorted()
    }

    /// The start dates a single period contributes.
    private static func starts(
        in periodStart: Date,
        event: ICSEvent,
        rule: ICSRecurrenceRule,
        calendar: Calendar
    ) -> [Date] {
        switch rule.frequency {
        case .daily:
            return [periodStart]

        case .weekly:
            guard !rule.byDay.isEmpty else { return [periodStart] }
            // Expand across the week containing `periodStart`.
            guard let weekStart = startOfWeek(for: periodStart, calendar: calendar) else { return [periodStart] }
            return rule.byDay
                .compactMap { day -> Date? in
                    let offset = (day.weekday - calendar.component(.weekday, from: weekStart) + 7) % 7
                    return calendar.date(byAdding: .day, value: offset, to: weekStart)
                }
                .compactMap { applyTime(of: event.start, to: $0, calendar: calendar) }

        case .monthly:
            var days: [Date]
            if !rule.byMonthDay.isEmpty {
                days = rule.byMonthDay
                    .compactMap { dayOfMonth(rule: $0, in: periodStart, calendar: calendar) }
            } else if !rule.byDay.isEmpty {
                days = rule.byDay.flatMap { day in
                    if day.ordinal != nil {
                        return nthWeekday(day, in: periodStart, calendar: calendar).map { [$0] } ?? []
                    }
                    return weekdays(day.weekday, in: periodStart, calendar: calendar)
                }
            } else {
                days = [periodStart]
            }
            let positioned = selectPositions(rule.bySetPositions, from: days, calendar: calendar)
            return positioned.compactMap { applyTime(of: event.start, to: $0, calendar: calendar) }

        case .yearly:
            return [periodStart]
        }
    }

    private static func advance(_ date: Date, by rule: ICSRecurrenceRule, calendar: Calendar) -> Date? {
        switch rule.frequency {
        case .daily: return calendar.date(byAdding: .day, value: rule.interval, to: date)
        case .weekly: return calendar.date(byAdding: .weekOfYear, value: rule.interval, to: date)
        case .monthly: return calendar.date(byAdding: .month, value: rule.interval, to: date)
        case .yearly: return calendar.date(byAdding: .year, value: rule.interval, to: date)
        }
    }

    private static func startOfWeek(for date: Date, calendar: Calendar) -> Date? {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start
    }

    /// Copies the wall-clock time of `source` onto `day`.
    private static func applyTime(of source: Date, to day: Date, calendar: Calendar) -> Date? {
        let time = calendar.dateComponents([.hour, .minute, .second], from: source)
        return calendar.date(
            bySettingHour: time.hour ?? 0,
            minute: time.minute ?? 0,
            second: time.second ?? 0,
            of: day
        )
    }

    /// BYMONTHDAY, supporting negatives counted from the end of the month.
    private static func dayOfMonth(rule day: Int, in month: Date, calendar: Calendar) -> Date? {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return nil }
        let resolved = day > 0 ? day : range.count + day + 1
        guard range.contains(resolved) else { return nil }
        var parts = calendar.dateComponents([.year, .month], from: month)
        parts.day = resolved
        return calendar.date(from: parts)
    }

    /// BYDAY with an ordinal inside a month, e.g. the 2nd Tuesday or last Friday.
    private static func nthWeekday(
        _ day: ICSRecurrenceRule.Day,
        in month: Date,
        calendar: Calendar
    ) -> Date? {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return nil }
        var parts = calendar.dateComponents([.year, .month], from: month)

        var matches: [Date] = []
        for dayNumber in range {
            parts.day = dayNumber
            guard let date = calendar.date(from: parts) else { continue }
            if calendar.component(.weekday, from: date) == day.weekday { matches.append(date) }
        }
        guard let ordinal = day.ordinal else { return matches.first }
        if ordinal > 0 {
            return ordinal <= matches.count ? matches[ordinal - 1] : nil
        }
        let fromEnd = matches.count + ordinal
        return fromEnd >= 0 && fromEnd < matches.count ? matches[fromEnd] : nil
    }

    private static func weekdays(_ weekday: Int, in month: Date, calendar: Calendar) -> [Date] {
        guard let range = calendar.range(of: .day, in: .month, for: month) else { return [] }
        var parts = calendar.dateComponents([.year, .month], from: month)
        return range.compactMap { dayNumber in
            parts.day = dayNumber
            guard let date = calendar.date(from: parts), calendar.component(.weekday, from: date) == weekday else {
                return nil
            }
            return date
        }
    }

    private static func selectPositions(
        _ positions: [Int], from unsortedDays: [Date], calendar: Calendar
    ) -> [Date] {
        let days = Array(Set(unsortedDays.map { calendar.startOfDay(for: $0) })).sorted()
        guard !positions.isEmpty else { return days }
        var selected: [Date] = []
        for position in positions where position != 0 {
            let index = position > 0 ? position - 1 : days.count + position
            if days.indices.contains(index) { selected.append(days[index]) }
        }
        return Array(Set(selected)).sorted()
    }
}
