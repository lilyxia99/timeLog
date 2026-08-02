import Foundation

/// Orders a mixed list of todos (plans) and memos for display.
///
/// Pending items keep their natural order and stay on top. Completed items
/// follow, **most recently completed first** — so ticking something off drops
/// it to the head of the completed group, right under the remaining work,
/// instead of burying it at the very bottom of the list.
enum TodoOrdering {
    struct Item: Equatable {
        let id: UUID
        let isDone: Bool
        let completedAt: Date?
        /// Tie-breaker among pending items, and among completed items that
        /// carry no timestamp (anything ticked off before completedAt existed).
        let sortKey: Double

        init(id: UUID, isDone: Bool, completedAt: Date? = nil, sortKey: Double = 0) {
            self.id = id
            self.isDone = isDone
            self.completedAt = completedAt
            self.sortKey = sortKey
        }
    }

    static func sorted(_ items: [Item]) -> [Item] {
        let pending = items.filter { !$0.isDone }.sorted { $0.sortKey < $1.sortKey }
        let done = items.filter(\.isDone).sorted { lhs, rhs in
            switch (lhs.completedAt, rhs.completedAt) {
            case let (l?, r?):
                if l != r { return l > r }          // newest completion first
                return lhs.sortKey < rhs.sortKey
            case (nil, _?):
                return false                        // untimed sinks below timed
            case (_?, nil):
                return true
            case (nil, nil):
                return lhs.sortKey < rhs.sortKey
            }
        }
        return pending + done
    }
}
