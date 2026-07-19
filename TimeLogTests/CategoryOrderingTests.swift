import XCTest

final class CategoryOrderingTests: XCTestCase {
    func makeCategories() -> [Category] {
        (0..<3).map { Category(name: "c\($0)", colorHex: "#000000", sortOrder: $0) }
    }

    func testMoveUpSwapsWithPrevious() {
        let cats = makeCategories()
        CategoryOrdering.moveUp(cats[1].id, in: cats)
        XCTAssertEqual(cats.sorted { $0.sortOrder < $1.sortOrder }.map(\.name), ["c1", "c0", "c2"])
    }

    func testMoveUpOnFirstItemIsNoOp() {
        let cats = makeCategories()
        CategoryOrdering.moveUp(cats[0].id, in: cats)
        XCTAssertEqual(cats.sorted { $0.sortOrder < $1.sortOrder }.map(\.name), ["c0", "c1", "c2"])
    }

    func testMoveDownSwapsWithNext() {
        let cats = makeCategories()
        CategoryOrdering.moveDown(cats[0].id, in: cats)
        XCTAssertEqual(cats.sorted { $0.sortOrder < $1.sortOrder }.map(\.name), ["c1", "c0", "c2"])
    }

    func testNextPaletteColorCyclesThroughTenColors() {
        XCTAssertEqual(CategoryOrdering.nextPaletteColor(existingCount: 0), "#E2637A")
        XCTAssertEqual(CategoryOrdering.nextPaletteColor(existingCount: 10), "#E2637A")
    }
}
