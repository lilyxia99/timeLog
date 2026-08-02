import SwiftData

enum PlanLinking {
    /// Links `entry` to `plan` and carries the plan's todo text into the time
    /// block's notes, appended on its own line.
    ///
    /// Appending (rather than replacing) keeps whatever the user already wrote,
    /// and the duplicate guard makes re-linking — or linking a plan whose text
    /// is already in the notes — a no-op rather than a growing pile of copies.
    static func link(entry: TimeEntry, to plan: PlanEntry, in context: ModelContext) {
        entry.setLinkedPlan(plan)
        entry.notes = appendedNotes(entry.notes, adding: plan.todo)
        try? context.save()
    }

    /// `notes` with `text` appended on a new line, or unchanged when `text` is
    /// blank or already present on one of its lines.
    static func appendedNotes(_ notes: String, adding text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return notes }
        let existingLines = notes
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !existingLines.contains(trimmed) else { return notes }
        return notes.isEmpty ? trimmed : "\(notes)\n\(trimmed)"
    }
}
