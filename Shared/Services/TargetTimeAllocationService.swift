import Foundation
import SwiftData

/// Maintains a non-overlapping 24-hour target-time allocation. Assigning a
/// range always overwrites what was there; adjacent pieces of the same
/// category are coalesced while separated pieces still contribute to one
/// category total in the chart.
enum TargetTimeAllocationService {
    static func assign(
        categoryID: UUID?,
        startMin: Int,
        endMin: Int,
        allocations: [TargetTimeAllocation],
        in context: ModelContext
    ) {
        let start = max(0, min(24 * 60, min(startMin, endMin)))
        let end = max(start, min(24 * 60, max(startMin, endMin)))
        guard end > start else { return }

        var survivors: [TargetTimeAllocation] = []
        for allocation in allocations {
            guard allocation.startMin < end && allocation.endMin > start else {
                survivors.append(allocation)
                continue
            }

            if allocation.startMin < start {
                let left = TargetTimeAllocation(
                    categoryID: allocation.categoryID,
                    startMin: allocation.startMin,
                    endMin: start
                )
                context.insert(left)
                survivors.append(left)
            }
            if allocation.endMin > end {
                let right = TargetTimeAllocation(
                    categoryID: allocation.categoryID,
                    startMin: end,
                    endMin: allocation.endMin
                )
                context.insert(right)
                survivors.append(right)
            }
            context.delete(allocation)
        }

        if let categoryID {
            let inserted = TargetTimeAllocation(categoryID: categoryID, startMin: start, endMin: end)
            context.insert(inserted)
            survivors.append(inserted)
        }

        coalesce(survivors, in: context)
        try? context.save()
    }

    private static func coalesce(_ allocations: [TargetTimeAllocation], in context: ModelContext) {
        let grouped = Dictionary(grouping: allocations, by: \.categoryID)
        for (_, group) in grouped {
            let sorted = group.sorted { lhs, rhs in
                lhs.startMin == rhs.startMin ? lhs.endMin < rhs.endMin : lhs.startMin < rhs.startMin
            }
            guard var current = sorted.first else { continue }
            for next in sorted.dropFirst() {
                if next.startMin <= current.endMin {
                    current.endMin = max(current.endMin, next.endMin)
                    context.delete(next)
                } else {
                    current = next
                }
            }
        }
    }
}
