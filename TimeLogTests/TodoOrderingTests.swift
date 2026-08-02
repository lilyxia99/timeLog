import XCTest

final class TodoOrderingTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func item(_ n: Int, done: Bool = false, completedOffset: TimeInterval? = nil) -> TodoOrdering.Item {
        TodoOrdering.Item(
            id: UUID(uuidString: "00000000-0000-0000-0000-0000000000\(String(format: "%02d", n))")!,
            isDone: done,
            completedAt: completedOffset.map { base.addingTimeInterval($0) },
            sortKey: Double(n)
        )
    }

    func testPendingItemsComeFirstInTheirOwnOrder() {
        let result = TodoOrdering.sorted([
            item(3, done: true, completedOffset: 10),
            item(1),
            item(2)
        ])
        XCTAssertEqual(result.map(\.sortKey), [1, 2, 3])
    }

    func testJustCompletedGoesToTheTopOfTheCompletedGroup() {
        // 2 was completed long ago, 5 just now — 5 must lead the done group.
        let result = TodoOrdering.sorted([
            item(1),
            item(2, done: true, completedOffset: 100),
            item(5, done: true, completedOffset: 900)
        ])
        XCTAssertEqual(result.map(\.sortKey), [1, 5, 2])
    }

    func testCompletedNeverOutranksPending() {
        let result = TodoOrdering.sorted([
            item(9, done: true, completedOffset: 900),
            item(1)
        ])
        XCTAssertFalse(result[0].isDone)
        XCTAssertTrue(result[1].isDone)
    }

    func testUntimedCompletionsSinkBelowTimedOnes() {
        let result = TodoOrdering.sorted([
            item(1, done: true),                       // legacy, no timestamp
            item(2, done: true, completedOffset: 50)
        ])
        XCTAssertEqual(result.map(\.sortKey), [2, 1])
    }

    func testStableAmongUntimedCompletions() {
        let result = TodoOrdering.sorted([item(4, done: true), item(2, done: true)])
        XCTAssertEqual(result.map(\.sortKey), [2, 4])
    }

    func testEmptyInputIsEmpty() {
        XCTAssertTrue(TodoOrdering.sorted([]).isEmpty)
    }
}
