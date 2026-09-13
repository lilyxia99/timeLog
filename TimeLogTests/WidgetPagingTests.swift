import XCTest

final class WidgetPagingTests: XCTestCase {
    private let items = Array(1...10)

    // MARK: - Clamping

    func testMaxOffsetLeavesAFullLastPage() {
        XCTAssertEqual(WidgetPaging.maxOffset(total: 10, pageSize: 4), 6)
    }

    func testMaxOffsetIsZeroWhenEverythingFits() {
        XCTAssertEqual(WidgetPaging.maxOffset(total: 3, pageSize: 5), 0)
    }

    func testClampRejectsNegativeAndOverlargeOffsets() {
        XCTAssertEqual(WidgetPaging.clamped(-5, total: 10, pageSize: 4), 0)
        XCTAssertEqual(WidgetPaging.clamped(99, total: 10, pageSize: 4), 6)
    }

    // MARK: - Paging

    func testFirstPage() {
        let page = WidgetPaging.page(items, offset: 0, pageSize: 4)
        XCTAssertEqual(page.rows, [1, 2, 3, 4])
        XCTAssertFalse(page.hasPrevious)
        XCTAssertTrue(page.hasNext)
    }

    func testMiddlePage() {
        let page = WidgetPaging.page(items, offset: 4, pageSize: 4)
        XCTAssertEqual(page.rows, [5, 6, 7, 8])
        XCTAssertTrue(page.hasPrevious)
        XCTAssertTrue(page.hasNext)
    }

    func testLastPageIsFullNotRagged() {
        let page = WidgetPaging.page(items, offset: 99, pageSize: 4)
        XCTAssertEqual(page.rows, [7, 8, 9, 10], "the final page should stay full")
        XCTAssertTrue(page.hasPrevious)
        XCTAssertFalse(page.hasNext)
    }

    func testEverythingFitsOnOnePage() {
        let page = WidgetPaging.page([1, 2], offset: 0, pageSize: 5)
        XCTAssertEqual(page.rows, [1, 2])
        XCTAssertFalse(page.hasPrevious)
        XCTAssertFalse(page.hasNext)
    }

    func testEmptyList() {
        let page = WidgetPaging.page([Int](), offset: 3, pageSize: 4)
        XCTAssertTrue(page.rows.isEmpty)
        XCTAssertFalse(page.hasPrevious)
        XCTAssertFalse(page.hasNext)
    }

    func testStaleOffsetPastTheEndSnapsBack() {
        // Items were deleted since the offset was stored.
        let page = WidgetPaging.page([1, 2, 3], offset: 40, pageSize: 4)
        XCTAssertEqual(page.rows, [1, 2, 3])
        XCTAssertEqual(page.offset, 0)
    }

    // MARK: - Advancing

    func testAdvanceStepsAPageAndStopsAtBothEnds() {
        let suite = "WidgetPagingTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 0)

        WidgetPaging.advance(direction: 1, total: 10, pageSize: 4, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 4)

        WidgetPaging.advance(direction: 1, total: 10, pageSize: 4, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 6, "clamped to the last full page")

        WidgetPaging.advance(direction: 1, total: 10, pageSize: 4, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 6, "cannot go past the end")

        WidgetPaging.advance(direction: -1, total: 10, pageSize: 4, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 2)

        WidgetPaging.advance(direction: -1, total: 10, pageSize: 4, defaults: defaults)
        WidgetPaging.advance(direction: -1, total: 10, pageSize: 4, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 0, "cannot go before the start")
    }

    func testEveryItemIsReachableByPagingThrough() {
        var seen: Set<Int> = []
        var offset = 0
        while true {
            let page = WidgetPaging.page(items, offset: offset, pageSize: 3)
            seen.formUnion(page.rows)
            guard page.hasNext else { break }
            offset = page.offset + 3
        }
        XCTAssertEqual(seen, Set(items), "paging must reach every todo")
    }

    func testShortcutPagingUsesLastRenderedTotalWithoutParameters() {
        let suite = "WidgetPagingShortcutTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        WidgetPaging.rememberTodoTotal(10, defaults: defaults)
        WidgetPaging.advanceShortcutPage(direction: 1, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 3)

        WidgetPaging.advanceShortcutPage(direction: 1, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 6)

        WidgetPaging.advanceShortcutPage(direction: -1, defaults: defaults)
        XCTAssertEqual(WidgetPaging.offset(defaults: defaults), 3)
    }
}
