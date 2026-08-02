import XCTest
import SwiftData

final class PlanLinkingTests: XCTestCase {
    func testLinkingAgainReplacesThePreviousPlan() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = try XCTUnwrap(try context.fetch(FetchDescriptor<Category>()).first)
        let day = Calendar.current.startOfDay(for: .now)
        let first = PlanEntry(category: category, date: day, startMin: 60, endMin: 120)
        let second = PlanEntry(category: category, date: day, startMin: 120, endMin: 180)
        let entry = TimeEntry(category: category, startTs: day, endTs: day.addingTimeInterval(60))
        context.insert(first)
        context.insert(second)
        context.insert(entry)

        PlanLinking.link(entry: entry, to: first, in: context)
        XCTAssertEqual(entry.linkedPlan?.id, first.id)

        PlanLinking.link(entry: entry, to: second, in: context)
        XCTAssertEqual(entry.linkedPlan?.id, second.id)
    }
}
