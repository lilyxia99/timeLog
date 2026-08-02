import Foundation

enum TimeEntryMergeDirection {
    case previous
    case next
}

struct TimeEntryMergePreview {
    let direction: TimeEntryMergeDirection
    let neighborID: UUID
    let categoryName: String
    let startTs: Date
    let endTs: Date?
    let notes: String

    var confirmationText: String {
        let endText = endTs?.formatted(date: .omitted, time: .shortened) ?? "现在"
        let notesText = notes.isEmpty ? "（无备注）" : String(notes.prefix(160))
        return "合并后分类：\(categoryName)\n时间：\(startTs.formatted(date: .omitted, time: .shortened)) – \(endText)\n备注预览：\(notesText)"
    }
}

enum TimeEntryMerge {
    static func combinedNotes(_ first: String, _ second: String) -> String {
        [first, second].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    static func preview(
        current: TimeEntry,
        neighbor: TimeEntry,
        direction: TimeEntryMergeDirection
    ) -> TimeEntryMergePreview {
        let notes: String
        let start: Date
        let end: Date?
        switch direction {
        case .previous:
            notes = combinedNotes(neighbor.notes, current.notes)
            start = neighbor.startTs
            end = current.endTs
        case .next:
            notes = combinedNotes(current.notes, neighbor.notes)
            start = current.startTs
            end = neighbor.endTs
        }
        return TimeEntryMergePreview(
            direction: direction,
            neighborID: neighbor.id,
            categoryName: current.category?.name ?? "未分类",
            startTs: start,
            endTs: end,
            notes: notes
        )
    }

    /// Expands the current entry over its neighbor while deliberately keeping
    /// the current entry's category. The caller deletes the neighbor afterward.
    static func apply(
        current: TimeEntry,
        neighbor: TimeEntry,
        direction: TimeEntryMergeDirection
    ) {
        switch direction {
        case .previous:
            current.startTs = neighbor.startTs
            current.notes = combinedNotes(neighbor.notes, current.notes)
        case .next:
            current.endTs = neighbor.endTs
            current.notes = combinedNotes(current.notes, neighbor.notes)
        }
        if current.linkedPlan == nil {
            current.setLinkedPlan(neighbor.linkedPlan)
        }
        // Carry over any linked todos from the absorbed neighbor (deduped).
        for memo in neighbor.linkedMemos where !current.linkedMemos.contains(where: { $0.id == memo.id }) {
            current.linkedMemos.append(memo)
        }
    }
}
