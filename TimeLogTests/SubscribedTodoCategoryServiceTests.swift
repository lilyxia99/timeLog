import XCTest

final class SubscribedTodoCategoryServiceTests: XCTestCase {
    func testRecurringSeriesReceivesCategoryOnEveryMaterializedOccurrence() {
        let subscriptionID = UUID()
        let category = Category(name: "教学", colorHex: "#123456", sortOrder: 0)
        let first = SubscribedTodo(
            uid: "one", subscriptionID: subscriptionID, title: "课",
            date: .now, startMin: 600, endMin: 660, isAllDay: false
        )
        let future = SubscribedTodo(
            uid: "two", subscriptionID: subscriptionID, title: "课",
            date: .now.addingTimeInterval(86_400 * 7), startMin: 600, endMin: 660, isAllDay: false
        )
        first.recurrenceID = "series"
        future.recurrenceID = "series"

        SubscribedTodoCategoryService.assign(category, to: first, all: [first, future])

        XCTAssertEqual(first.category?.id, category.id)
        XCTAssertEqual(future.category?.id, category.id)
    }

    func testOneOffEventOnlyChangesSelectedRow() {
        let subscriptionID = UUID()
        let category = Category(name: "教学", colorHex: "#123456", sortOrder: 0)
        let first = SubscribedTodo(
            uid: "one", subscriptionID: subscriptionID, title: "课",
            date: .now, startMin: 600, endMin: 660, isAllDay: false
        )
        let other = SubscribedTodo(
            uid: "two", subscriptionID: subscriptionID, title: "课",
            date: .now, startMin: 700, endMin: 760, isAllDay: false
        )

        SubscribedTodoCategoryService.assign(category, to: first, all: [first, other])

        XCTAssertEqual(first.category?.id, category.id)
        XCTAssertNil(other.category)
    }
}
