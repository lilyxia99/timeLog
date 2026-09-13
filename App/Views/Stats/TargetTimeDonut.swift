import SwiftUI

/// A 24-hour circular time track. Unlike an ordinary pie chart, an arc's
/// position corresponds to its time of day, which makes direct drag selection
/// possible while the legend still combines separated arcs of one category.
struct TargetTimeDonut: View {
    struct SelectionRange: Equatable {
        let startMin: Int
        let endMin: Int
    }

    struct Segment: Identifiable {
        let id: String
        let bucketID: String
        let startMin: Int
        let endMin: Int
        let color: Color
        let name: String
    }

    struct Bucket: Identifiable {
        let id: String
        let name: String
        let color: Color
        let milliseconds: Double
    }

    let segments: [Segment]
    let buckets: [Bucket]
    let granularity: Int
    let isInteractive: Bool
    let centerTitle: String
    /// A completed drag that is waiting for the user to choose a category.
    /// Keeping it here makes the chosen clock range visible after the finger
    /// leaves the ring.
    let persistentSelectionRanges: [SelectionRange]
    let onRangesSelected: ([SelectionRange]) -> Void

    init(
        segments: [Segment],
        buckets: [Bucket],
        granularity: Int,
        isInteractive: Bool,
        centerTitle: String,
        persistentSelectionRanges: [SelectionRange] = [],
        onRangesSelected: @escaping ([SelectionRange]) -> Void
    ) {
        self.segments = segments
        self.buckets = buckets
        self.granularity = granularity
        self.isInteractive = isInteractive
        self.centerTitle = centerTitle
        self.persistentSelectionRanges = persistentSelectionRanges
        self.onRangesSelected = onRangesSelected
    }

    @State private var dragStartMin: Int?
    @State private var dragCurrentMin: Int?

    private let ringWidth: CGFloat = 26
    private let labelGutter: CGFloat = 112

    private var selectedRanges: [SelectionRange] {
        guard let dragStartMin, let dragCurrentMin else { return [] }
        return ranges(from: dragStartMin, to: dragCurrentMin)
    }

    var body: some View {
        GeometryReader { geo in
            let center = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let radius = max(32, min((geo.size.width - labelGutter * 2) / 2, geo.size.height / 2 - 18) - ringWidth / 2)
            let labels = bucketLabels(center: center, radius: radius, size: geo.size)

            ZStack {
                Canvas { context, _ in
                    for segment in segments {
                        stroke(
                            segment: segment,
                            center: center,
                            radius: radius,
                            color: segment.color,
                            width: ringWidth,
                            context: &context
                        )
                    }

                    for (index, selectedRange) in persistentSelectionRanges.enumerated() {
                        let preview = Segment(
                            id: "persisted-preview-\(index)",
                            bucketID: "persisted-preview",
                            startMin: selectedRange.startMin,
                            endMin: selectedRange.endMin,
                            color: .primary,
                            name: ""
                        )
                        selectionStroke(segment: preview, center: center, radius: radius, context: &context)
                    }

                    for (index, selectedRange) in selectedRanges.enumerated() {
                        let preview = Segment(
                            id: "preview-\(index)",
                            bucketID: "preview",
                            startMin: selectedRange.startMin,
                            endMin: selectedRange.endMin,
                            color: .primary,
                            name: ""
                        )
                        selectionStroke(segment: preview, center: center, radius: radius, context: &context)
                    }

                    drawClockTicks(center: center, radius: radius, context: &context)

                    for label in labels {
                        var line = Path()
                        line.move(to: label.anchor)
                        line.addLine(to: label.elbow)
                        line.addLine(to: CGPoint(x: label.isRight ? label.textPoint.x - 3 : label.textPoint.x + 3, y: label.textPoint.y))
                        context.stroke(line, with: .color(label.color.opacity(0.7)), lineWidth: 1)
                    }
                }

                ForEach(labels) { label in
                    Text("\(label.name) \(label.percentText)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(width: labelGutter, alignment: label.isRight ? .leading : .trailing)
                        .position(
                            x: label.isRight ? label.textPoint.x + labelGutter / 2 : label.textPoint.x - labelGutter / 2,
                            y: label.textPoint.y
                        )
                }

                ForEach(Array(stride(from: 0, through: 24, by: 3)), id: \.self) { hour in
                    let point = clockLabelPoint(hour: hour, center: center, radius: radius)
                    Text("\(hour)")
                        .font(.system(size: 9, weight: hour % 6 == 0 ? .bold : .regular))
                        .foregroundStyle(.secondary)
                        .position(point)
                }

                VStack(spacing: 2) {
                    Text(centerTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("24时0分")
                        .font(.title3.bold())
                }
                .position(center)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard isInteractive else { return }
                        if dragStartMin == nil {
                            dragStartMin = snappedMinute(at: value.startLocation, center: center)
                        }
                        dragCurrentMin = snappedMinute(at: value.location, center: center)
                    }
                    .onEnded { value in
                        guard isInteractive else { return }
                        let start = dragStartMin ?? snappedMinute(at: value.startLocation, center: center)
                        let end = snappedMinute(at: value.location, center: center)
                        onRangesSelected(ranges(from: start, to: end))
                        dragStartMin = nil
                        dragCurrentMin = nil
                    }
            )
        }
    }

    private func snappedMinute(at point: CGPoint, center: CGPoint) -> Int {
        var radians = atan2(point.y - center.y, point.x - center.x) + .pi / 2
        if radians < 0 { radians += .pi * 2 }
        let raw = Int((radians / (.pi * 2) * Double(24 * 60)).rounded())
        return GranularitySnapping.snap(minute: raw, granularity: max(1, granularity))
    }

    /// The shorter arc is selected. When it crosses midnight it becomes two
    /// persisted ranges, so a 23:00–07:00 sleep target remains eight hours.
    private func ranges(from first: Int, to second: Int) -> [SelectionRange] {
        if first == second {
            return [.init(startMin: first, endMin: min(24 * 60, first + max(1, granularity)))]
        }
        let low = min(first, second)
        let high = max(first, second)
        if high - low <= 12 * 60 {
            return [.init(startMin: low, endMin: high)]
        }
        return [
            .init(startMin: high, endMin: 24 * 60),
            .init(startMin: 0, endMin: low)
        ]
    }

    private func stroke(
        segment: Segment,
        center: CGPoint,
        radius: CGFloat,
        color: Color,
        width: CGFloat,
        context: inout GraphicsContext
    ) {
        guard segment.endMin > segment.startMin else { return }
        let start = Angle.degrees(-90 + Double(segment.startMin) / 4)
        let end = Angle.degrees(-90 + Double(segment.endMin) / 4)
        var path = Path()
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        context.stroke(path, with: .color(color), lineWidth: width)
    }

    private func selectionStroke(segment: Segment, center: CGPoint, radius: CGFloat, context: inout GraphicsContext) {
        guard segment.endMin > segment.startMin else { return }
        let start = Angle.degrees(-90 + Double(segment.startMin) / 4)
        let end = Angle.degrees(-90 + Double(segment.endMin) / 4)
        var path = Path()
        path.addArc(center: center, radius: radius, startAngle: start, endAngle: end, clockwise: false)
        // The translucent halo remains readable on both light and dark
        // category colors; the dashed white line makes an active drag explicit.
        context.stroke(path, with: .color(.accentColor.opacity(0.35)), lineWidth: ringWidth + 10)
        context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
    }

    private func drawClockTicks(center: CGPoint, radius: CGFloat, context: inout GraphicsContext) {
        for hour in stride(from: 0, through: 21, by: 3) {
            let angle = (-90 + Double(hour) * 15) * .pi / 180
            let cosine = CGFloat(cos(angle))
            let sine = CGFloat(sin(angle))
            let outer = CGPoint(x: center.x + cosine * (radius + ringWidth / 2 + 3), y: center.y + sine * (radius + ringWidth / 2 + 3))
            let inner = CGPoint(x: center.x + cosine * (radius + ringWidth / 2 - 4), y: center.y + sine * (radius + ringWidth / 2 - 4))
            var tick = Path()
            tick.move(to: inner)
            tick.addLine(to: outer)
            context.stroke(tick, with: .color(.secondary.opacity(0.65)), lineWidth: hour % 6 == 0 ? 1.5 : 1)
        }
    }

    private func clockLabelPoint(hour: Int, center: CGPoint, radius: CGFloat) -> CGPoint {
        // Keep 24 visibly separate from 0 although they share the same clock point.
        let angle = (-90 + Double(hour % 24) * 15) * .pi / 180
        let distance = radius + ringWidth / 2 + 17
        let shift: CGFloat = hour == 24 ? 12 : (hour == 0 ? -12 : 0)
        return CGPoint(x: center.x + CGFloat(cos(angle)) * distance + shift, y: center.y + CGFloat(sin(angle)) * distance)
    }

    private struct Label: Identifiable {
        let id: String
        let name: String
        let percentText: String
        let color: Color
        let anchor: CGPoint
        let elbow: CGPoint
        let textPoint: CGPoint
        let isRight: Bool
    }

    private func bucketLabels(center: CGPoint, radius: CGFloat, size: CGSize) -> [Label] {
        let outer = radius + ringWidth / 2
        let elbowRadius = outer + 12
        let total = Double(24 * 60)
        return buckets.compactMap { bucket -> Label? in
            guard let segment = segments
                .filter({ $0.bucketID == bucket.id })
                .max(by: { ($0.endMin - $0.startMin) < ($1.endMin - $1.startMin) })
            else { return nil }
            let midpoint = Double(segment.startMin + segment.endMin) / 2
            let radians = (-90 + midpoint / 4) * .pi / 180
            let cosine = CGFloat(cos(radians))
            let sine = CGFloat(sin(radians))
            let isRight = cosine >= 0
            let anchor = CGPoint(x: center.x + cosine * outer, y: center.y + sine * outer)
            let elbow = CGPoint(x: center.x + cosine * elbowRadius, y: center.y + sine * elbowRadius)
            let textPoint = CGPoint(
                x: isRight ? center.x + elbowRadius + 6 : center.x - elbowRadius - 6,
                y: min(max(10, elbow.y), size.height - 10)
            )
            return Label(
                id: bucket.id,
                name: bucket.name,
                percentText: String(format: "%.1f%%", bucket.milliseconds / (total * 60_000) * 100),
                color: bucket.color,
                anchor: anchor,
                elbow: elbow,
                textPoint: textPoint,
                isRight: isRight
            )
        }
    }
}
