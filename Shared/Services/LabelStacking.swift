import CoreGraphics

enum LabelStacking {
    /// Pushes desired label positions apart so neighbours are at least
    /// `minSpacing` apart while staying inside `bounds` and preserving order.
    ///
    /// Input must be sorted ascending. Sweeps down enforcing spacing, then
    /// sweeps back up if the stack overflowed the lower edge.
    static func resolve(
        _ desired: [CGFloat],
        minSpacing: CGFloat,
        bounds: ClosedRange<CGFloat>
    ) -> [CGFloat] {
        guard !desired.isEmpty else { return [] }

        var result = desired
        result[0] = max(result[0], bounds.lowerBound)
        for i in 1..<result.count {
            result[i] = max(result[i], result[i - 1] + minSpacing)
        }

        // If the stack ran past the bottom, walk back up from the last item.
        if let last = result.last, last > bounds.upperBound {
            result[result.count - 1] = bounds.upperBound
            for i in stride(from: result.count - 2, through: 0, by: -1) {
                result[i] = min(result[i], result[i + 1] - minSpacing)
            }
        }
        return result
    }
}
