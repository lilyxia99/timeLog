import XCTest

final class BlockLabelTests: XCTestCase {
    func testNotesComeFirstThenCategory() {
        XCTAssertEqual(BlockLabel.title(detail: "写周报", category: "工作"), "写周报-工作")
    }

    func testWithoutDetailOnlyTheCategoryShows() {
        XCTAssertEqual(BlockLabel.title(detail: "", category: "工作"), "工作")
        XCTAssertEqual(BlockLabel.title(detail: "   ", category: "工作"), "工作")
    }

    func testWithoutCategoryOnlyTheDetailShows() {
        XCTAssertEqual(BlockLabel.title(detail: "写周报", category: nil), "写周报")
        XCTAssertEqual(BlockLabel.title(detail: "写周报", category: ""), "写周报")
    }

    func testBothMissingGivesEmptyLabel() {
        XCTAssertEqual(BlockLabel.title(detail: "", category: nil), "")
    }

    func testOnlyTheFirstLineOfAMultiLineNoteIsUsed() {
        XCTAssertEqual(
            BlockLabel.title(detail: "第一行\n第二行\n第三行", category: "工作"),
            "第一行-工作"
        )
    }

    func testSurroundingWhitespaceIsTrimmed() {
        XCTAssertEqual(BlockLabel.title(detail: "  写周报  ", category: "  工作 "), "写周报-工作")
    }
}
