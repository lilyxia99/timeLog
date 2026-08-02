import Foundation

/// Picks which slice of a chronological list a fixed-height widget shows.
///
/// The newest entry must always be on screen, so the window is anchored to the
/// newest end rather than to the start of the list:
/// - ascending (oldest → newest): keep the **last** `limit`, newest at bottom
/// - descending (newest → oldest): keep the **first** `limit`, newest at top
///
/// Naively taking `prefix(limit)` of an ascending list shows the oldest notes
/// and hides everything just written — the exact thing this avoids.
enum WaterfallWindow {
    /// - Parameter items: ordered oldest first.
    static func visible<T>(_ items: [T], ascending: Bool, limit: Int) -> [T] {
        guard limit > 0 else { return [] }
        guard items.count > limit else {
            return ascending ? items : items.reversed()
        }
        // Both branches keep the newest `limit` items; only the reading
        // direction differs.
        let newest = Array(items.suffix(limit))
        return ascending ? newest : newest.reversed()
    }

    /// Same newest-anchored window, but budgeted by **rendered lines** instead
    /// of row count, so notes can wrap to their full text without overflowing a
    /// widget's fixed height. Fewer, longer notes are shown rather than
    /// truncating any of them.
    ///
    /// Always yields at least one item — a single note longer than the whole
    /// budget still gets shown rather than leaving the widget blank.
    static func visible<T>(
        _ items: [T],
        ascending: Bool,
        lineBudget: Int,
        lines: (T) -> Int
    ) -> [T] {
        guard lineBudget > 0, !items.isEmpty else { return [] }

        var picked: [T] = []
        var used = 0
        // Walk from the newest backwards so the newest note is never the one
        // dropped.
        for item in items.reversed() {
            let cost = max(1, lines(item))
            if !picked.isEmpty, used + cost > lineBudget { break }
            picked.append(item)
            used += cost
        }
        // `picked` is newest-first at this point.
        return ascending ? picked.reversed() : picked
    }

    /// Rough wrapped-line count for a note, used only for budgeting.
    ///
    /// Explicit newlines always break, and each resulting line is divided by
    /// how many characters fit across the widget. Deliberately an estimate:
    /// being off by one line shifts how many notes fit, never truncates text.
    static func estimatedLines(_ text: String, charsPerLine: Int) -> Int {
        guard charsPerLine > 0 else { return 1 }
        let paragraphs = text.split(separator: "\n", omittingEmptySubsequences: false)
        return paragraphs.reduce(0) { total, paragraph in
            let count = paragraph.count
            return total + max(1, Int(ceil(Double(count) / Double(charsPerLine))))
        }
    }
}
