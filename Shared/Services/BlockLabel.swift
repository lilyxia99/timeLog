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
