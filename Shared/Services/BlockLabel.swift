import CoreGraphics
import Foundation

/// Builds the short label drawn inside a time block.
///
/// Actual (recorded) blocks read `备注-分类`, mirroring how plan blocks read
/// `待办-分类`, so a glance at either track answers "what was this?" before
/// "which bucket did it go in?".
enum BlockLabel {
    /// - Parameters:
    ///   - detail: the block's own text — a time block's notes, or a plan's todo.
    ///   - category: the category name, or nil/empty when uncategorised.
    /// Splits a label across a block's per-hour segments so the text *continues*
    /// downward instead of restarting on every row.
    ///
    /// A block is drawn as one view per hour it spans. Each of those used to
    /// render the whole label clipped to one line, so a long note showed its
    /// first few characters over and over. Handing each segment the slice that
    /// follows the previous one turns the stack of rows into flowing text.
    ///
    /// - Parameter capacities: how many characters each segment can show, in
    ///   order. Estimated from pixel width by the caller.
    static func flowed(_ text: String, capacities: [Int]) -> [String] {
        var remaining = Substring(text)
        return capacities.map { capacity in
            guard capacity > 0, !remaining.isEmpty else { return "" }
            let take = min(capacity, remaining.count)
            let slice = remaining.prefix(take)
            remaining = remaining.dropFirst(take)
            return String(slice)
        }
    }

    /// Rough character capacity for a segment of `width` points at `fontSize`.
    ///
    /// CJK glyphs are about one em wide and Latin roughly half that; assuming
    /// the wider case keeps text from being cut off mid-row.
    static func capacity(width: CGFloat, fontSize: CGFloat) -> Int {
        guard width > 0, fontSize > 0 else { return 0 }
        return max(0, Int(width / fontSize))
    }

    static func title(detail: String, category: String?) -> String {
        let head = detail
            .trimmingCharacters(in: .whitespacesAndNewlines)
            // Only the first line fits on a block.
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        let tail = (category ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if head.isEmpty { return tail }
        if tail.isEmpty { return head }
        return "\(head)-\(tail)"
    }
}
