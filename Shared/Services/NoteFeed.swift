import Foundation

/// Builds the notes waterfall: notes across a span of days, in reading order,
/// with day separators and optional text search.
///
/// The view used to render a single day, so there was nothing to scroll into.
/// Feeding it a window of days instead lets scrolling past the end reach
/// earlier ones, while the caller still knows which day is on screen.
enum NoteFeed {
    /// One thing the waterfall can draw.
    enum Item: Equatable {
        case dayHeader(Date)
        /// Index back into the caller's own array — the feed never needs to
        /// know about SwiftData models.
        case note(index: Int, day: Date, timestamp: Date)
    }

    /// A note as far as the feed is concerned.
    struct Note: Equatable {
        let index: Int
        let timestamp: Date
        let text: String
        /// Extra searchable text, e.g. the category name.
        let subtitle: String

        init(index: Int, timestamp: Date, text: String, subtitle: String = "") {
            self.index = index
            self.timestamp = timestamp
            self.text = text
            self.subtitle = subtitle
        }
    }

    /// Whether `note` matches `query`, case- and diacritic-insensitively.
    /// An empty query matches everything.
    static func matches(_ note: Note, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let haystack = "\(note.text)\n\(note.subtitle)"
        return haystack.range(
            of: trimmed,
            options: [.caseInsensitive, .diacriticInsensitive]
        ) != nil
    }

    /// Groups `notes` by day and lays them out for display.
    ///
    /// - Parameters:
    ///   - days: the day window to show, any order; only these days appear.
    ///   - ascending: oldest-first when true, which also decides whether the
    ///     newest note sits at the bottom or the top.
    ///   - query: text filter; days left with nothing are dropped entirely.
    static func items(
        notes: [Note],
        days: [Date],
        ascending: Bool,
        query: String = "",
        calendar: Calendar = .current
    ) -> [Item] {
        let wanted = Set(days.map { calendar.startOfDay(for: $0) })
        var byDay: [Date: [Note]] = [:]
        for note in notes where matches(note, query: query) {
            let day = calendar.startOfDay(for: note.timestamp)
            guard wanted.contains(day) else { continue }
            byDay[day, default: []].append(note)
        }

        let orderedDays = byDay.keys.sorted { ascending ? $0 < $1 : $0 > $1 }
        return orderedDays.flatMap { day -> [Item] in
            let sorted = (byDay[day] ?? []).sorted {
                ascending ? $0.timestamp < $1.timestamp : $0.timestamp > $1.timestamp
            }
            return [.dayHeader(day)] + sorted.map {
                .note(index: $0.index, day: day, timestamp: $0.timestamp)
            }
        }
    }

    /// The window of days to load, counting back from `anchor`.
    ///
    /// Always includes the anchor day itself, so an empty today still shows its
    /// own header rather than silently jumping to an older day.
    static func days(endingAt anchor: Date, count: Int, calendar: Calendar = .current) -> [Date] {
        let start = calendar.startOfDay(for: anchor)
        return (0..<max(1, count)).compactMap {
            calendar.date(byAdding: .day, value: -$0, to: start)
        }
    }
}
