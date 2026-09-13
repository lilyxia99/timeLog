import Foundation

/// Resolves a day's planned-time ownership without double-counting overlaps.
///
/// Every minute belongs to at most one block. Higher-priority sources claim a
/// minute first; equal-priority blocks keep their input order so the result is
/// deterministic even when two events from the same calendar overlap.
enum PlannedTimeStats {
    enum Priority: Int, Comparable {
        case subscription = 1
        case notion = 2
        case directPlan = 3

        static func < (lhs: Priority, rhs: Priority) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    struct Block: Equatable {
        let id: String
        let startMin: Int
        let endMin: Int
        let bucketID: String
        let bucketName: String
        let colorHex: String
        let priority: Priority
    }

    /// A portion of the day removed from the planned-time denominator. Ranges
    /// from actual and planned blocks are merged minute-by-minute, so their
    /// overlap is never subtracted twice.
    struct Exclusion: Equatable {
        let startMin: Int
        let endMin: Int
    }

    struct Bucket: Identifiable, Equatable {
        let id: String
        let name: String
        let colorHex: String
        let milliseconds: Double
    }

    struct Result: Equatable {
        let buckets: [Bucket]
        let excludedMilliseconds: Double

        var totalMilliseconds: Double {
            buckets.reduce(0) { $0 + $1.milliseconds }
        }

        var availableMilliseconds: Double {
            max(0, 86_400_000 - excludedMilliseconds)
        }
    }

    /// Minute-by-minute ownership retained for clock-positioned displays.
    /// `owners[index] == nil` means that minute is available but unplanned;
    /// `excludedMinutes[index]` means it was removed from the day's denominator.
    struct Resolution: Equatable {
        let owners: [Block?]
        let excludedMinutes: [Bool]
    }

    static func resolve(blocks: [Block], excluding exclusions: [Exclusion] = []) -> Resolution {
        let ordered = blocks.enumerated().sorted { lhs, rhs in
            if lhs.element.priority != rhs.element.priority {
                return lhs.element.priority > rhs.element.priority
            }
            return lhs.offset < rhs.offset
        }

        var excludedMinutes = [Bool](repeating: false, count: 24 * 60)
        for exclusion in exclusions {
            let start = max(0, min(24 * 60, exclusion.startMin))
            let end = max(start, min(24 * 60, exclusion.endMin))
            for minute in start..<end {
                excludedMinutes[minute] = true
            }
        }

        var owners = [Block?](repeating: nil, count: 24 * 60)
        for (_, block) in ordered {
            let start = max(0, min(24 * 60, block.startMin))
            let end = max(start, min(24 * 60, block.endMin))
            guard end > start else { continue }
            for minute in start..<end where !excludedMinutes[minute] && owners[minute] == nil {
                owners[minute] = block
            }
        }
        return Resolution(owners: owners, excludedMinutes: excludedMinutes)
    }

    static func calculate(blocks: [Block], excluding exclusions: [Exclusion] = []) -> Result {
        let resolution = resolve(blocks: blocks, excluding: exclusions)

        var minutesByBucket: [String: Int] = [:]
        var metadata: [String: (name: String, colorHex: String)] = [:]
        for block in resolution.owners.compactMap({ $0 }) {
            minutesByBucket[block.bucketID, default: 0] += 1
            if metadata[block.bucketID] == nil {
                metadata[block.bucketID] = (block.bucketName, block.colorHex)
            }
        }

        let buckets = minutesByBucket.compactMap { id, minutes -> Bucket? in
            guard let item = metadata[id] else { return nil }
            return Bucket(
                id: id,
                name: item.name,
                colorHex: item.colorHex,
                milliseconds: Double(minutes) * 60_000
            )
        }
        .sorted { lhs, rhs in
            if lhs.milliseconds != rhs.milliseconds {
                return lhs.milliseconds > rhs.milliseconds
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return Result(
            buckets: buckets,
            excludedMilliseconds: Double(resolution.excludedMinutes.filter { $0 }.count) * 60_000
        )
    }
}
