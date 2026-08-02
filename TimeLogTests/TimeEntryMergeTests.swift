import XCTest

final class TimeEntryMergeTests: XCTestCase {
    func testMergingPreviousExpandsCurrentAndKeepsCurrentCategory() {
        let previousCategory = Category(name: "上一项", colorHex: "#111111", sortOrder: 0)
        let currentCategory = Category(name: "这一项", colorHex: "#222222", sortOrder: 1)
        let previous = TimeEntry(
            category: previousCategory,
            startTs: Date(timeIntervalSince1970: 100),
            endTs: Date(timeIntervalSince1970: 200),
            notes: "上一条备注"
        )
        let current = TimeEntry(
            category: currentCategory,
            startTs: Date(timeIntervalSince1970: 200),
            endTs: Date(timeIntervalSince1970: 300),
            notes: "当前备注"
        )

        TimeEntryMerge.apply(current: current, neighbor: previous, direction: .previous)

        XCTAssertEqual(current.category?.id, currentCategory.id)
        XCTAssertEqual(current.startTs, previous.startTs)
        XCTAssertEqual(current.endTs, Date(timeIntervalSince1970: 300))
        XCTAssertEqual(current.notes, "上一条备注\n当前备注")
    }

    func testMergePreviewUsesTheResultingCurrentCategoryAndNoteOrder() {
        let currentCategory = Category(name: "保留分类", colorHex: "#222222", sortOrder: 1)
        let current = TimeEntry(
            category: currentCategory,
            startTs: Date(timeIntervalSince1970: 200),
            endTs: Date(timeIntervalSince1970: 300),
            notes: "当前"
        )
        let next = TimeEntry(
            category: nil,
            startTs: Date(timeIntervalSince1970: 300),
            endTs: Date(timeIntervalSince1970: 400),
            notes: "下一项"
        )

        let preview = TimeEntryMerge.preview(current: current, neighbor: next, direction: .next)

        XCTAssertEqual(preview.categoryName, "保留分类")
        XCTAssertEqual(preview.startTs, current.startTs)
        XCTAssertEqual(preview.endTs, next.endTs)
        XCTAssertEqual(preview.notes, "当前\n下一项")
    }
}
