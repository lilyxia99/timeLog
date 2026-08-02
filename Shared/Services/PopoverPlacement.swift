import CoreGraphics

enum PopoverPlacement {
    /// Vertical offset for a popover anchored under (or over) a block row, kept
    /// entirely inside the grid so it can never slide under the tab bar.
    ///
    /// Prefers below the block, falls back to above, and finally clamps so the
    /// card's bottom edge sits on the grid's bottom edge.
    static func y(
        blockY: CGFloat,
        hourHeight: CGFloat,
        cardHeight: CGFloat,
        gridHeight: CGFloat,
        gap: CGFloat = 4
    ) -> CGFloat {
        let below = blockY + hourHeight + gap
        if below + cardHeight <= gridHeight {
            return below
        }
        let above = blockY - cardHeight - gap
        if above >= 0 {
            return above
        }
        return max(0, min(gridHeight - cardHeight, blockY))
    }
}
