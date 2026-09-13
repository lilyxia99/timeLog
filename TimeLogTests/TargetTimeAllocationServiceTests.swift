import XCTest
import SwiftData

final class TargetTimeAllocationServiceTests: XCTestCase {
    private func allocations(in context: ModelContext) throws -> [TargetTimeAllocation] {
        try context.fetch(FetchDescriptor<TargetTimeAllocation>())
    }

    func testReplacingRangeSplitsExistingAllocationAndClearingLeavesAGap() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let first = UUID()
        let second = UUID()

        TargetTimeAllocationService.assign(
            categoryID: first, startMin: 9 * 60, endMin: 12 * 60,
            allocations: try allocations(in: context), in: context
        )
        TargetTimeAllocationService.assign(
            categoryID: second, startMin: 10 * 60, endMin: 11 * 60,
            allocations: try allocations(in: context), in: context
        )

        let split = try allocations(in: context).sorted { $0.startMin < $1.startMin }
        XCTAssertEqual(split.count, 3)
        XCTAssertEqual(split[0].categoryID, first)
        XCTAssertEqual(split[0].startMin, 9 * 60)
        XCTAssertEqual(split[0].endMin, 10 * 60)
        XCTAssertEqual(split[1].categoryID, second)
        XCTAssertEqual(split[1].startMin, 10 * 60)
        XCTAssertEqual(split[1].endMin, 11 * 60)
        XCTAssertEqual(split[2].categoryID, first)
        XCTAssertEqual(split[2].startMin, 11 * 60)
        XCTAssertEqual(split[2].endMin, 12 * 60)

        TargetTimeAllocationService.assign(
            categoryID: nil, startMin: 10 * 60, endMin: 11 * 60,
            allocations: try allocations(in: context), in: context
        )
        let cleared = try allocations(in: context).sorted { $0.startMin < $1.startMin }
        XCTAssertEqual(cleared.count, 2)
        XCTAssertEqual(cleared[0].categoryID, first)
        XCTAssertEqual(cleared[0].startMin, 9 * 60)
        XCTAssertEqual(cleared[0].endMin, 10 * 60)
        XCTAssertEqual(cleared[1].categoryID, first)
        XCTAssertEqual(cleared[1].startMin, 11 * 60)
        XCTAssertEqual(cleared[1].endMin, 12 * 60)
    }

    func testAdjacentAssignmentsForSameCategoryAreMerged() throws {
        let container = ModelContainerFactory.makeInMemoryForTesting()
        let context = ModelContext(container)
        let category = UUID()

        TargetTimeAllocationService.assign(
            categoryID: category, startMin: 8 * 60, endMin: 9 * 60,
            allocations: try allocations(in: context), in: context
        )
        TargetTimeAllocationService.assign(
            categoryID: category, startMin: 9 * 60, endMin: 10 * 60,
            allocations: try allocations(in: context), in: context
        )

        let result = try allocations(in: context)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.startMin, 8 * 60)
        XCTAssertEqual(result.first?.endMin, 10 * 60)
    }
}
