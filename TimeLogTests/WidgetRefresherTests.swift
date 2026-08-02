import XCTest

final class WidgetRefresherTests: XCTestCase {
    func testNoRunningEntryAndNoActivityMeansNoAction() {
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: nil, hasActiveActivity: false, remainingMs: 1000
        )
        XCTAssertEqual(action, .none)
    }

    func testRunningEntryWithNoActivityStarts() {
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let entry = TimeEntry(category: cat, startTs: .now, endTs: nil)
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: entry, hasActiveActivity: false, remainingMs: 1000
        )
        guard case .start(let state) = action else {
            return XCTFail("expected .start, got \(action)")
        }
        XCTAssertEqual(state.categoryName, "创作")
        XCTAssertEqual(state.remainingMs, 1000)
        XCTAssertNotNil(state.remainingEndTs)
    }

    func testRunningEntryWithExistingActivityUpdates() {
        let cat = Category(name: "创作", colorHex: "#E2637A", sortOrder: 0)
        let entry = TimeEntry(category: cat, startTs: .now, endTs: nil)
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: entry, hasActiveActivity: true, remainingMs: 500
        )
        guard case .update(let state) = action else {
            return XCTFail("expected .update, got \(action)")
        }
        XCTAssertEqual(state.remainingMs, 500)
    }

    func testNoRunningEntryWithExistingActivityEnds() {
        let action = WidgetRefresher.decideActivityAction(
            runningEntry: nil, hasActiveActivity: true, remainingMs: 500
        )
        XCTAssertEqual(action, .end)
    }
}
