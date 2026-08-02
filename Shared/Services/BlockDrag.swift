import Foundation

/// Pure minute-range math for dragging a plan block, ported from the source
/// web app's blockDragMove: move shifts both ends, resizeStart/resizeEnd move
/// one end. Deltas are snapped to the granularity and clamped to the day.
enum BlockDrag {
    enum Mode { case move, resizeStart, resizeEnd }

    /// Snap a raw minute delta to the nearest granularity multiple.
    static func snapDelta(_ rawDelta: Int, granularity: Int) -> Int {
        let g = max(1, granularity)
        return Int((Double(rawDelta) / Double(g)).rounded()) * g
    }

    /// Apply a snapped delta to (startMin, endMin) for the given mode.
    static func apply(
        mode: Mode,
        origStart: Int,
        origEnd: Int,
        delta: Int,
        granularity: Int
    ) -> (startMin: Int, endMin: Int) {
        let g = max(1, granularity)
        switch mode {
        case .move:
            let duration = origEnd - origStart
            let newStart = max(0, min(1440 - duration, origStart + delta))
            return (newStart, newStart + duration)
        case .resizeStart:
            let newStart = max(0, min(origEnd - g, origStart + delta))
            return (newStart, origEnd)
        case .resizeEnd:
            let newEnd = max(origStart + g, min(1440, origEnd + delta))
            return (origStart, newEnd)
        }
    }
}
