import SwiftUI

/// A category-colored time block, independent of whether it came from a
/// TimeEntry or a PlanEntry.
struct GridBlock: Identifiable {
    let id: UUID
    let startMin: Int
    let endMin: Int
    let color: Color
    /// Colour of the label drawn on the block, from the category's setting.
    var textColor: Color = .white
    let name: String
    /// Number of plain todos (Memo) linked to this block — rendered as a white
    /// ✓ badge after the label so a block can show how many todos it covers.
    var linkedTodoCount: Int = 0
    var dimmed: Bool = false
    var completionMarked: Bool = false
    var draggable: Bool = true
    var highlighted: Bool = false
}

private struct ActiveBlockDrag {
    let id: UUID
    let mode: BlockDrag.Mode
    let origStart: Int
    let origEnd: Int
    let pressTime: Date
    let anchorMin: Int
    var activated: Bool
    var delta: Int
}

/// Renders blocks inside one hour-row track (hours vertical, minutes horizontal),
/// splitting each block into per-hour segments the way the source app does.
///
/// Hold a block briefly then drag to move it; hold and drag its left/right edge
/// handle to change start/end. A plain tap opens the block for editing. All three
/// live in one DragGesture so they can never fight each other, and positions are
/// resolved from absolute coordinates in `spaceName` so a drag works across rows.
///
/// A move/resize that would overlap another block in this same track freezes in
/// place instead of committing — entries and plans must never overlap themselves.
///
/// Set `blocksInteractive` to false to disable all per-block gestures (move,
/// resize, tap-to-open) — used by the Timeline grid's "记录" mode, where blocks
/// are inert and every touch belongs to the container's create/overwrite drag.
struct BlockTrack: View {
    let blocks: [GridBlock]
    let hourHeight: CGFloat
    let trackWidth: CGFloat
    let baseX: CGFloat
    let granularity: Int
    let spaceName: String
    var blocksInteractive: Bool = true
    /// When true a move/resize may be dragged across a sibling instead of
    /// freezing at the last free position; `onCommit` then receives the
    /// overlapping range and the caller decides what to do about it (the plan
    /// track asks the user to overwrite, fill gaps, or cancel).
    var allowsOverlap: Bool = false
    /// Maps a point in `spaceName` to an absolute minute-of-day.
    let minuteAt: (CGPoint) -> Int
    let onTap: (UUID) -> Void
    /// Optional. Providing it delays single taps by `doubleTapWindow`.
    var onDoubleTap: ((UUID) -> Void)?
    let onCommit: (UUID, Int, Int) -> Void

    @State private var activeDrag: ActiveBlockDrag?
    @State private var pendingTap: (id: UUID, work: DispatchWorkItem)?

    /// How long the touch must be held before it starts moving the block.
    private let holdToDrag: TimeInterval = 0.22
    private let tapSlop: CGFloat = 10
    private let doubleTapWindow: TimeInterval = 0.28
    private let handleWidth: CGFloat = 12

    var body: some View {
        // `.offset` does not grow the layout, so without an explicit full-size
        // frame the ZStack stays one-segment tall and blocks offset below it
        // render but never receive touches.
        ZStack(alignment: .topLeading) {
            ForEach(blocks) { block in
                let originalRange = (block.startMin, block.endMin)
                let originalSegments = minutesToSegments(startMin: block.startMin, endMin: block.endMin)
                let previewRange = previewedRange(for: block)
                let isDragging = activeDrag?.id == block.id && activeDrag?.activated == true

                // Keep the original interaction views alive for the whole
                // gesture. If a resize crosses an hour boundary, rebuilding
                // the edge handle on another segment would otherwise cancel
                // the active DragGesture at exactly the row edge.
                // The label flows across the block's hour rows rather than
                // restarting on each one, so a long note stays readable.
                let labelSlices = BlockLabel.flowed(
                    block.name,
                    capacities: originalSegments.map {
                        BlockLabel.capacity(width: $0.widthFrac * trackWidth, fontSize: 10)
                    }
                )
                ForEach(Array(originalSegments.enumerated()), id: \.offset) { index, seg in
                    segmentView(
                        block: block,
                        seg: seg,
                        isFirst: index == 0,
                        isLast: index == originalSegments.count - 1,
                        range: originalRange,
                        isDragging: false,
                        label: index < labelSlices.count ? labelSlices[index] : ""
                    )
                    .opacity(isDragging ? 0.001 : 1)
                }

                if isDragging {
                    let previewSegments = minutesToSegments(startMin: previewRange.0, endMin: previewRange.1)
                    ForEach(Array(previewSegments.enumerated()), id: \.offset) { index, seg in
                        previewSegmentView(
                            block: block,
                            seg: seg,
                            isFirst: index == 0
                        )
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func previewedRange(for block: GridBlock) -> (Int, Int) {
        guard let drag = activeDrag, drag.id == block.id, drag.activated else {
            return (block.startMin, block.endMin)
        }
        let r = BlockDrag.apply(
            mode: drag.mode,
            origStart: drag.origStart,
            origEnd: drag.origEnd,
            delta: drag.delta,
            granularity: granularity
        )
        return (r.startMin, r.endMin)
    }

    private func canDrag(_ block: GridBlock) -> Bool {
        blocksInteractive && block.draggable
    }

    @ViewBuilder
    private func segmentView(
        block: GridBlock,
        seg: HourSegment,
        isFirst: Bool,
        isLast: Bool,
        range: (Int, Int),
        isDragging: Bool,
        label: String? = nil
    ) -> some View {
        let width = max(2, seg.widthFrac * trackWidth)
        let height = max(3, hourHeight - 2)
        let draggable = canDrag(block)
        // A no-op onTapGesture still attaches a live recognizer that can
        // steal the touch from the container's drag-to-select gesture behind
        // it, so the modifier itself must be skipped entirely when unused —
        // not just given an empty closure.
        let tappableForDetail = blocksInteractive && !block.draggable
        // A solid Rectangle still wins hit-testing over whatever's behind it
        // in the ZStack even with no gesture attached (SwiftUI/UIKit only
        // route a touch to the frontmost hit-tested view's own gesture
        // chain, not through to an unrelated sibling) — so a fully inert
        // block (Record mode) must explicitly opt out of hit-testing to let
        // the container's drag-to-select gesture underneath receive the touch.
        let interactive = draggable || tappableForDetail

        let fill = segmentFill(block: block, seg: seg, isFirst: isFirst, height: height, label: label)
            .gesture(draggable ? blockGesture(block: block, range: range, mode: .move) : nil)

        ZStack(alignment: .leading) {
            if tappableForDetail {
                // Running blocks cannot be dragged, but they must still use
                // the same delayed single-tap / immediate double-tap routing
                // as movable blocks. Calling `onTap` directly here meant a
                // double tap on a fresh running block could never open notes.
                fill.onTapGesture { registerTap(on: block.id) }
            } else {
                fill
            }

            if draggable && isFirst && (!isLast || width > handleWidth * 1.5) {
                edgeHandle(block: block, range: range, mode: .resizeStart, height: height)
            }
            if draggable && isLast && (!isFirst || width > handleWidth * 1.5) {
                edgeHandle(block: block, range: range, mode: .resizeEnd, height: height)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .allowsHitTesting(interactive)
        .frame(width: width, height: height)
        .scaleEffect(isDragging ? 1.04 : 1.0)
        .shadow(color: isDragging ? .black.opacity(0.35) : .clear, radius: isDragging ? 3 : 0)
        .offset(x: baseX + seg.leftFrac * trackWidth, y: CGFloat(seg.hour) * hourHeight + 1)
        .zIndex(isDragging ? 10 : 0)
    }

    private func segmentFill(
        block: GridBlock,
        seg: HourSegment,
        isFirst: Bool,
        height: CGFloat,
        label: String? = nil
    ) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(block.color.opacity(block.dimmed ? 0.4 : 0.82))
            .overlay {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(
                        block.highlighted ? Color.yellow : Color.clear,
                        lineWidth: block.highlighted ? 2 : 0
                    )
            }
            .overlay(alignment: .leading) {
                if !(label ?? block.name).isEmpty, seg.widthFrac > 0.12, height >= 9 {
                    HStack(spacing: 2) {
                        if block.completionMarked && isFirst {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10, weight: .bold))
                                .opacity(1)
                        }
                        Text(label ?? block.name)
                            .font(.system(size: 10, weight: .semibold))
                            .lineLimit(1)
                        if block.linkedTodoCount > 0 && isFirst {
                            HStack(spacing: 1) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 9, weight: .bold))
                                if block.linkedTodoCount > 1 {
                                    Text("\(block.linkedTodoCount)")
                                        .font(.system(size: 9, weight: .bold))
                                }
                            }
                        }
                    }
                    .foregroundStyle(block.textColor)
                    .padding(.leading, 2)
                }
            }
            .contentShape(Rectangle())
    }

    private func previewSegmentView(block: GridBlock, seg: HourSegment, isFirst: Bool) -> some View {
        let width = max(2, seg.widthFrac * trackWidth)
        let height = max(3, hourHeight - 2)
        return segmentFill(block: block, seg: seg, isFirst: isFirst, height: height)
            .allowsHitTesting(false)
            .frame(width: width, height: height)
            .scaleEffect(1.04)
            .shadow(color: .black.opacity(0.35), radius: 3)
            .offset(x: baseX + seg.leftFrac * trackWidth, y: CGFloat(seg.hour) * hourHeight + 1)
            .zIndex(10)
    }

    private func edgeHandle(block: GridBlock, range: (Int, Int), mode: BlockDrag.Mode, height: CGFloat) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.001))
            .frame(width: handleWidth, height: height)
            .overlay(
                Capsule()
                    .fill(.white.opacity(0.75))
                    .frame(width: 2, height: max(4, height - 5))
            )
            .contentShape(Rectangle())
            .highPriorityGesture(blockGesture(block: block, range: range, mode: mode))
    }

    /// True if [candidateStart, candidateEnd) would overlap any *other* block in this track.
    private func wouldOverlapSibling(_ blockID: UUID, candidateStart: Int, candidateEnd: Int) -> Bool {
        blocks.contains { sibling in
            sibling.id != blockID &&
                IntervalMath.overlaps((sibling.startMin, sibling.endMin), (candidateStart, candidateEnd))
        }
    }

    /// One gesture handles hold-then-drag *and* tap, so they cannot conflict.
    private func blockGesture(block: GridBlock, range: (Int, Int), mode: BlockDrag.Mode) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(spaceName))
            .onChanged { value in
                var state = activeDrag ?? ActiveBlockDrag(
                    id: block.id,
                    mode: mode,
                    origStart: range.0,
                    origEnd: range.1,
                    pressTime: value.time,
                    anchorMin: minuteAt(value.startLocation),
                    activated: false,
                    delta: 0
                )
                guard state.id == block.id, state.mode == mode else { return }

                if !state.activated, value.time.timeIntervalSince(state.pressTime) >= holdToDrag {
                    state.activated = true
                }
                if state.activated {
                    let current = minuteAt(value.location)
                    let candidateDelta = BlockDrag.snapDelta(current - state.anchorMin, granularity: granularity)
                    let candidateRange = BlockDrag.apply(
                        mode: mode, origStart: state.origStart, origEnd: state.origEnd,
                        delta: candidateDelta, granularity: granularity
                    )
                    // Freeze at the last non-overlapping delta instead of
                    // committing a position that overlaps a sibling block —
                    // unless the caller opts into resolving overlaps itself.
                    if allowsOverlap || !wouldOverlapSibling(
                        block.id,
                        candidateStart: candidateRange.startMin,
                        candidateEnd: candidateRange.endMin
                    ) {
                        state.delta = candidateDelta
                    }
                }
                activeDrag = state
            }
            .onEnded { value in
                defer { activeDrag = nil }
                guard let state = activeDrag, state.id == block.id else { return }

                let moved = hypot(value.translation.width, value.translation.height)
                if state.activated && state.delta != 0 {
                    let r = BlockDrag.apply(
                        mode: state.mode,
                        origStart: state.origStart,
                        origEnd: state.origEnd,
                        delta: state.delta,
                        granularity: granularity
                    )
                    onCommit(state.id, r.startMin, r.endMin)
                } else if moved < tapSlop {
                    registerTap(on: state.id)
                }
            }
    }

    /// Routes a tap to `onTap` or `onDoubleTap`.
    ///
    /// When a double-tap handler exists the single tap has to be held back for
    /// the double-tap window, otherwise the first tap's side effect (opening
    /// the detail sheet) would fire before the second tap arrives. Without a
    /// handler the tap dispatches immediately, so other tracks keep their
    /// latency-free taps.
    private func registerTap(on id: UUID) {
        guard onDoubleTap != nil else {
            onTap(id)
            return
        }
        if let pending = pendingTap, pending.id == id {
            pending.work.cancel()
            pendingTap = nil
            onDoubleTap?(id)
            return
        }
        pendingTap?.work.cancel()
        let work = DispatchWorkItem {
            pendingTap = nil
            onTap(id)
        }
        pendingTap = (id, work)
        DispatchQueue.main.asyncAfter(deadline: .now() + doubleTapWindow, execute: work)
    }
}
