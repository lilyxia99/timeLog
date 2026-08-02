import XCTest

final class WaterfallWindowTests: XCTestCase {
    /// Oldest first, so 5 is the newest note.
    private let items = [1, 2, 3, 4, 5]

    func testAscendingPutsNewestLast() {
        XCTAssertEqual(WaterfallWindow.visible(items, ascending: true, limit: 10), [1, 2, 3, 4, 5])
    }

    func testDescendingPutsNewestFirst() {
        XCTAssertEqual(WaterfallWindow.visible(items, ascending: false, limit: 10), [5, 4, 3, 2, 1])
    }

    func testAscendingOverflowKeepsTheNewestNotTheOldest() {
        // The bug this guards: prefix(3) would show 1,2,3 and hide the newest.
        XCTAssertEqual(WaterfallWindow.visible(items, ascending: true, limit: 3), [3, 4, 5])
    }

    func testDescendingOverflowKeepsTheNewest() {
        XCTAssertEqual(WaterfallWindow.visible(items, ascending: false, limit: 3), [5, 4, 3])
    }

    func testNewestIsAlwaysPresentInEitherDirection() {
        for ascending in [true, false] {
            for limit in 1...6 {
                let window = WaterfallWindow.visible(items, ascending: ascending, limit: limit)
                XCTAssertTrue(window.contains(5), "newest missing (ascending=\(ascending), limit=\(limit))")
            }
        }
    }

    func testNewestSitsAtTheExpectedEnd() {
        XCTAssertEqual(WaterfallWindow.visible(items, ascending: true, limit: 3).last, 5)
        XCTAssertEqual(WaterfallWindow.visible(items, ascending: false, limit: 3).first, 5)
    }

    func testExactFitIsNotTruncated() {
        XCTAssertEqual(WaterfallWindow.visible(items, ascending: true, limit: 5), [1, 2, 3, 4, 5])
    }

    func testEmptyAndZeroLimit() {
        XCTAssertTrue(WaterfallWindow.visible([Int](), ascending: true, limit: 3).isEmpty)
        XCTAssertTrue(WaterfallWindow.visible(items, ascending: true, limit: 0).isEmpty)
    }

    // MARK: - Line estimation

    func testShortTextIsOneLine() {
        XCTAssertEqual(WaterfallWindow.estimatedLines("hello", charsPerLine: 20), 1)
    }

    func testWrappingCountsEveryWrappedLine() {
        XCTAssertEqual(WaterfallWindow.estimatedLines(String(repeating: "a", count: 41), charsPerLine: 20), 3)
    }

    func testExplicitNewlinesAlwaysBreak() {
        XCTAssertEqual(WaterfallWindow.estimatedLines("a\nb\nc", charsPerLine: 20), 3)
    }

    func testEmptyTextStillOccupiesALine() {
        XCTAssertEqual(WaterfallWindow.estimatedLines("", charsPerLine: 20), 1)
    }

    // MARK: - Line-budgeted window

    private func budgeted(_ costs: [Int], ascending: Bool, budget: Int) -> [Int] {
        WaterfallWindow.visible(costs, ascending: ascending, lineBudget: budget) { $0 }
    }

    func testBudgetFitsAsManyNotesAsWillActuallyRender() {
        // Costs oldest→newest; budget 6 fits the newest 2+3 = 5 lines.
        XCTAssertEqual(budgeted([4, 2, 3], ascending: true, budget: 6), [2, 3])
    }

    func testBudgetAlwaysKeepsTheNewest() {
        XCTAssertEqual(budgeted([1, 1, 5], ascending: true, budget: 6).last, 5)
        XCTAssertEqual(budgeted([1, 1, 5], ascending: false, budget: 6).first, 5)
    }

    func testASingleOverlongNoteIsStillShown() {
        // One note costing more than the whole budget must not blank the widget.
        XCTAssertEqual(budgeted([2, 99], ascending: true, budget: 5), [99])
    }

    func testDescendingBudgetPutsNewestFirst() {
        XCTAssertEqual(budgeted([1, 2, 3], ascending: false, budget: 10), [3, 2, 1])
    }

    func testAscendingBudgetPutsNewestLast() {
        XCTAssertEqual(budgeted([1, 2, 3], ascending: true, budget: 10), [1, 2, 3])
    }

    func testZeroBudgetAndEmptyInput() {
        XCTAssertTrue(budgeted([1, 2], ascending: true, budget: 0).isEmpty)
        XCTAssertTrue(budgeted([], ascending: true, budget: 10).isEmpty)
    }
}
