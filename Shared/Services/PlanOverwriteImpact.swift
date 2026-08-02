import Foundation

/// Works out which existing plans a new plan block would *destroy*, as opposed
/// to merely trim.
///
/// Recording over a plan silently deletes any plan it fully covers. For a
/// recurring todo that also throws away its completion history, so the caller
/// needs to know before it happens — even in the otherwise no-questions-asked
/// record mode.
enum PlanOverwriteImpact {
    struct Candidate: Equatable {
        let id: UUID
        let startMin: Int
        let endMin: Int
        let isRecurring: Bool

        init(id: UUID, startMin: Int, endMin: Int, isRecurring: Bool) {
            self.id = id
            self.startMin = startMin
            self.endMin = endMin
            self.isRecurring = isRecurring
        }
    }

    /// Plans that would be removed outright, mirroring `PlanAssignment.commit`:
    /// a plan entirely inside the new range cannot be trimmed into anything, so
    /// it is deleted.
    static func destroyed(
        among candidates: [Candidate],
        startMin: Int,
        endMin: Int
    ) -> [Candidate] {
        candidates.filter { $0.startMin >= startMin && $0.endMin <= endMin }
    }

    /// Of those, the recurring ones — the deletions worth interrupting for,
    /// because they take completion history with them.
    static func destroyedRecurring(
        among candidates: [Candidate],
        startMin: Int,
        endMin: Int
    ) -> [Candidate] {
        destroyed(among: candidates, startMin: startMin, endMin: endMin).filter(\.isRecurring)
    }
}
