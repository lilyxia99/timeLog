import XCTest

final class PopoverPlacementTests: XCTestCase {
    let hourHeight: CGFloat = 20
    let gridHeight: CGFloat = 480 // 24 * 20

    func testPlacesBelowBlockWhenItFits() {
        let y = PopoverPlacement.y(blockY: 40, hourHeight: hourHeight, cardHeight: 260, gridHeight: gridHeight)
        XCTAssertEqual(y, 64, "40 + 20 + 4 gap")
    }

    func testFlipsAboveBlockWhenBelowWouldOverflow() {
        // Block at hour 18 (y=360): below would end at 360+20+4+260 = 644 > 480.
        let y = PopoverPlacement.y(blockY: 360, hourHeight: hourHeight, cardHeight: 260, gridHeight: gridHeight)
        XCTAssertEqual(y, 96, "360 - 260 - 4")
        XCTAssertGreaterThanOrEqual(y, 0)
        XCTAssertLessThanOrEqual(y + 260, gridHeight)
    }

    func testClampsInsideGridWhenNeitherSideFits() {
        // A card taller than the space above and below.
        let y = PopoverPlacement.y(blockY: 200, hourHeight: hourHeight, cardHeight: 460, gridHeight: gridHeight)
        XCTAssertEqual(y, 20, "clamped so the card's bottom lands on the grid bottom")
        XCTAssertLessThanOrEqual(y + 460, gridHeight)
    }

    func testNeverReturnsNegativeYWhenCardTallerThanGrid() {
        let y = PopoverPlacement.y(blockY: 300, hourHeight: hourHeight, cardHeight: 600, gridHeight: gridHeight)
        XCTAssertEqual(y, 0)
    }

    func testBottomRowBlockStaysFullyInsideGrid() {
        // The reported bug: a block near the bottom pushed the card under the tab bar.
        let blockY = gridHeight - hourHeight // last hour row
        let cardHeight: CGFloat = 260
        let y = PopoverPlacement.y(blockY: blockY, hourHeight: hourHeight, cardHeight: cardHeight, gridHeight: gridHeight)
        XCTAssertLessThanOrEqual(y + cardHeight, gridHeight)
        XCTAssertGreaterThanOrEqual(y, 0)
    }
}
