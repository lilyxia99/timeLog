import SwiftUI

/// Donut chart whose slice labels sit outside the ring, each connected by a
/// leader line. Labels on each side are de-overlapped vertically, so crowded
/// small slices stay readable.
struct DonutChart: View {
    struct Slice: Identifiable {
        let id: String
        let color: Color
        let value: Double
        let name: String
    }

    let slices: [Slice]

    private let ringWidth: CGFloat = 26
    private let elbowGap: CGFloat = 12
    private let labelGutter: CGFloat = 118
    private let minLabelSpacing: CGFloat = 18

    private struct PlacedLabel: Identifiable {
        let id: String
        let name: String
        let percentText: String
        let color: Color
        let anchor: CGPoint   // on the ring's outer edge
        let elbow: CGPoint    // radially outward from the anchor
        let textPoint: CGPoint
        let isRight: Bool
    }

    private var total: Double {
        max(1, slices.reduce(0) { $0 + $1.value })
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            // Leave room on both sides for the labels.
            let ringRadius = max(28, min((size.width - labelGutter * 2) / 2, size.height / 2 - 18) - ringWidth / 2)
            let placed = layoutLabels(center: center, ringRadius: ringRadius, size: size)

            ZStack {
                Canvas { canvasContext, _ in
                    var startAngle = Angle.degrees(-90)
                    for slice in slices {
                        let sweep = Angle.degrees(slice.value / total * 360)
                        let endAngle = startAngle + sweep
                        var path = Path()
                        path.addArc(
                            center: center, radius: ringRadius,
                            startAngle: startAngle, endAngle: endAngle, clockwise: false
                        )
                        canvasContext.stroke(path, with: .color(slice.color), lineWidth: ringWidth)
                        startAngle = endAngle
                    }

                    for label in placed {
                        var line = Path()
                        line.move(to: label.anchor)
                        line.addLine(to: label.elbow)
                        line.addLine(to: CGPoint(
                            x: label.isRight ? label.textPoint.x - 3 : label.textPoint.x + 3,
                            y: label.textPoint.y
                        ))
                        canvasContext.stroke(line, with: .color(label.color.opacity(0.75)), lineWidth: 1)
                    }
                }

                ForEach(placed) { label in
                    Text("\(label.name) \(label.percentText)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(
                            width: labelGutter,
                            alignment: label.isRight ? .leading : .trailing
                        )
                        .position(
                            x: label.isRight
                                ? label.textPoint.x + labelGutter / 2
                                : label.textPoint.x - labelGutter / 2,
                            y: label.textPoint.y
                        )
                }

                VStack(spacing: 2) {
                    Text("总时长")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(TimeFormatting.fmtDur(slices.reduce(0) { $0 + $1.value }))
                        .font(.title3.bold())
                }
                .position(center)
            }
        }
    }

    /// Places one label per slice outside the ring, then pushes each side's
    /// labels apart vertically so their text never collides.
    private func layoutLabels(center: CGPoint, ringRadius: CGFloat, size: CGSize) -> [PlacedLabel] {
        struct Candidate {
            let slice: Slice
            let midRadians: Double
            let anchor: CGPoint
            let elbow: CGPoint
            let isRight: Bool
        }

        let outerEdge = ringRadius + ringWidth / 2
        let elbowRadius = outerEdge + elbowGap

        var candidates: [Candidate] = []
        var startDegrees = -90.0
        for slice in slices {
            let sweepDegrees = slice.value / total * 360
            guard sweepDegrees > 0 else {
                startDegrees += sweepDegrees
                continue
            }
            let midDegrees = startDegrees + sweepDegrees / 2
            let mid = midDegrees * Double.pi / 180
            let cosMid = CGFloat(Foundation.cos(mid))
            let sinMid = CGFloat(Foundation.sin(mid))
            candidates.append(
                Candidate(
                    slice: slice,
                    midRadians: mid,
                    anchor: CGPoint(x: center.x + cosMid * outerEdge, y: center.y + sinMid * outerEdge),
                    elbow: CGPoint(x: center.x + cosMid * elbowRadius, y: center.y + sinMid * elbowRadius),
                    isRight: cosMid >= 0
                )
            )
            startDegrees += sweepDegrees
        }

        let bounds: ClosedRange<CGFloat> = 8...max(9, size.height - 8)
        var result: [PlacedLabel] = []

        for isRight in [true, false] {
            let side = candidates
                .filter { $0.isRight == isRight }
                .sorted { $0.elbow.y < $1.elbow.y }
            let resolvedY = LabelStacking.resolve(
                side.map(\.elbow.y),
                minSpacing: minLabelSpacing,
                bounds: bounds
            )
            let textX = isRight ? center.x + elbowRadius + 6 : center.x - elbowRadius - 6

            for (index, candidate) in side.enumerated() {
                let percent = candidate.slice.value / total * 100
                result.append(
                    PlacedLabel(
                        id: candidate.slice.id,
                        name: candidate.slice.name,
                        percentText: String(format: "%.1f%%", percent),
                        color: candidate.slice.color,
                        anchor: candidate.anchor,
                        elbow: CGPoint(x: candidate.elbow.x, y: resolvedY[index]),
                        textPoint: CGPoint(x: textX, y: resolvedY[index]),
                        isRight: isRight
                    )
                )
            }
        }
        return result
    }
}
