import Foundation

/// One VEVENT worth of the fields this app cares about.
struct ICSEvent: Equatable {
    let uid: String
    let summary: String
    let start: Date
    let end: Date?
    let isAllDay: Bool
    /// Raw RRULE value, e.g. `FREQ=WEEKLY;BYDAY=MO,WE`. Nil for one-off events.
    var rrule: String?
    /// Stable ID shared by the occurrences of a repeating event. It is kept
    /// separate from `uid` because providers such as EventKit give every
    /// occurrence its own event identifier.
    var recurrenceID: String? = nil
    /// Occurrences the feed explicitly cancelled.
    var exdates: [Date] = []
    /// Detail fields, shown on the event's own page. Empty when absent.
    var location: String = ""
    var notes: String = ""
    var url: String = ""

    init(
        uid: String,
        summary: String,
        start: Date,
        end: Date?,
        isAllDay: Bool,
        rrule: String? = nil,
        recurrenceID: String? = nil,
        exdates: [Date] = [],
        location: String = "",
        notes: String = "",
        url: String = ""
    ) {
        self.uid = uid
        self.summary = summary
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.rrule = rrule
        self.recurrenceID = recurrenceID
        self.exdates = exdates
        self.location = location
        self.notes = notes
        self.url = url
    }

    var isRecurring: Bool { rrule != nil }
}

/// Minimal iCalendar (RFC 5545) reader for subscribed calendars.
///
/// Deliberately narrow: it pulls UID / SUMMARY / DTSTART / DTEND out of VEVENT
/// blocks and ignores everything else (alarms, attendees, recurrence rules).
/// Subscription feeds published by Google/Apple/Outlook already expand most
/// recurring events into individual VEVENTs, and anything left unexpanded is
/// simply skipped rather than guessed at.
enum ICSParser {
    static func parse(_ text: String, calendar: Calendar = .current) -> [ICSEvent] {
        var events: [ICSEvent] = []
        var current: [String: (params: [String: String], value: String)] = [:]
        // EXDATE may appear on several lines, so it cannot live in `current`,
        // where each name holds only the last value seen.
        var exdateLines: [(params: [String: String], value: String)] = []
        var insideEvent = false

        for line in unfold(text) {
            let upper = line.uppercased()
            if upper == "BEGIN:VEVENT" {
                insideEvent = true
                current = [:]
                exdateLines = []
                continue
            }
            if upper == "END:VEVENT" {
                if insideEvent,
                   let event = makeEvent(from: current, exdateLines: exdateLines, calendar: calendar) {
                    events.append(event)
                }
                insideEvent = false
                current = [:]
                exdateLines = []
                continue
            }
            guard insideEvent, let (name, params, value) = splitProperty(line) else { continue }
            if name == "EXDATE" {
                exdateLines.append((params, value))
            } else {
                current[name] = (params, value)
            }
        }
        return events
    }

    // MARK: - Line handling

    /// Joins RFC 5545 folded lines: a line starting with a space or tab is a
    /// continuation of the previous one.
    static func unfold(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result: [String] = []
        for raw in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if let first = line.first, first == " " || first == "\t", !result.isEmpty {
                result[result.count - 1] += String(line.dropFirst())
            } else if !line.isEmpty {
                result.append(line)
            }
        }
        return result
    }

    /// Splits `NAME;PARAM=X:VALUE` into its three parts.
    static func splitProperty(_ line: String) -> (name: String, params: [String: String], value: String)? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let head = String(line[line.startIndex..<colon])
        let value = String(line[line.index(after: colon)...])

        let headParts = head.split(separator: ";").map(String.init)
        guard let name = headParts.first?.uppercased() else { return nil }

        var params: [String: String] = [:]
        for part in headParts.dropFirst() {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { params[kv[0].uppercased()] = kv[1] }
        }
        return (name, params, value)
    }

    /// Reverses RFC 5545 TEXT escaping.
    static func unescapeText(_ value: String) -> String {
        var out = ""
        var iterator = value.makeIterator()
        while let ch = iterator.next() {
            guard ch == "\\" else {
                out.append(ch)
                continue
            }
            switch iterator.next() {
            case "n", "N": out.append("\n")
            case "," : out.append(",")
            case ";" : out.append(";")
            case "\\": out.append("\\")
            case let other?: out.append(other)
            case nil: break
            }
        }
        return out
    }

    // MARK: - Dates

    /// Parses the three DATE-TIME shapes that appear in practice:
    /// `20260715T090000Z` (UTC), `20260715T090000` (local/TZID) and
    /// `20260715` (VALUE=DATE, all-day).
    static func parseDate(
        _ value: String,
        params: [String: String],
        calendar: Calendar = .current
    ) -> (date: Date, isAllDay: Bool)? {
        let raw = value.trimmingCharacters(in: .whitespaces)
        var cal = calendar

        let isDateOnly = params["VALUE"]?.uppercased() == "DATE" || raw.count == 8
        if isDateOnly {
            guard raw.count >= 8,
                  let year = Int(raw.prefix(4)),
                  let month = Int(raw.dropFirst(4).prefix(2)),
                  let dayNum = Int(raw.dropFirst(6).prefix(2)),
                  let date = cal.date(from: DateComponents(year: year, month: month, day: dayNum))
            else { return nil }
            return (date, true)
        }

        guard raw.count >= 15 else { return nil }
        let isUTC = raw.hasSuffix("Z")
        if isUTC { cal.timeZone = TimeZone(identifier: "UTC") ?? cal.timeZone }
        else if let tzid = params["TZID"], let zone = TimeZone(identifier: tzid) { cal.timeZone = zone }

        let digits = raw.replacingOccurrences(of: "Z", with: "")
        guard digits.count >= 15,
              let year = Int(digits.prefix(4)),
              let month = Int(digits.dropFirst(4).prefix(2)),
              let dayNum = Int(digits.dropFirst(6).prefix(2)),
              let hour = Int(digits.dropFirst(9).prefix(2)),
              let minute = Int(digits.dropFirst(11).prefix(2)),
              let second = Int(digits.dropFirst(13).prefix(2)),
              let date = cal.date(from: DateComponents(
                  year: year, month: month, day: dayNum,
                  hour: hour, minute: minute, second: second
              ))
        else { return nil }
        return (date, false)
    }

    private static func makeEvent(
        from fields: [String: (params: [String: String], value: String)],
        exdateLines: [(params: [String: String], value: String)] = [],
        calendar: Calendar
    ) -> ICSEvent? {
        guard let dtstart = fields["DTSTART"],
              let parsedStart = parseDate(dtstart.value, params: dtstart.params, calendar: calendar)
        else { return nil }

        let summary = fields["SUMMARY"].map { unescapeText($0.value) } ?? ""
        // A feed without UIDs is malformed but common enough; fall back to
        // something stable so refreshes still match the same event.
        let uid = fields["UID"]?.value.trimmingCharacters(in: .whitespaces)
            ?? "\(summary)-\(parsedStart.date.timeIntervalSince1970)"

        var end: Date?
        if let dtend = fields["DTEND"],
           let parsedEnd = parseDate(dtend.value, params: dtend.params, calendar: calendar) {
            end = parsedEnd.date
        }

        // EXDATE lines carry comma-separated date lists.
        let exdates = exdateLines.flatMap { line in
            line.value.split(separator: ",").compactMap {
                parseDate(String($0), params: line.params, calendar: calendar)?.date
            }
        }

        return ICSEvent(
            uid: uid,
            summary: summary,
            start: parsedStart.date,
            end: end,
            isAllDay: parsedStart.isAllDay,
            rrule: fields["RRULE"]?.value,
            exdates: exdates,
            location: fields["LOCATION"].map { unescapeText($0.value) } ?? "",
            notes: fields["DESCRIPTION"].map { unescapeText($0.value) } ?? "",
            url: fields["URL"]?.value.trimmingCharacters(in: .whitespaces) ?? ""
        )
    }
}
