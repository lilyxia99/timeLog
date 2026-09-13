import XCTest

final class PlannedTimeStatsTests: XCTestCase {
    private func block(
        _ id: String,
        _ start: Int,
        _ end: Int,
        bucket: String,
        priority: PlannedTimeStats.Priority
    ) -> PlannedTimeStats.Block {
        .init(
            id: id,
            startMin: start,
            endMin: end,
            bucketID: bucket,
            bucketName: bucket,
            colorHex: "#000000",
            priority: priority
        )
    }

    func testDirectPlanWinsAndSubscriptionOnlyKeepsUncoveredMinutes() {
        let result = PlannedTimeStats.calculate(blocks: [
            block("system", 9 * 60, 11 * 60, bucket: "系统", priority: .subscription),
            block("plan", 10 * 60, 12 * 60, bucket: "创作", priority: .directPlan)
        ])
        XCTAssertEqual(result.buckets.first(where: { $0.id == "创作" })?.milliseconds, 120 * 60_000)
        XCTAssertEqual(result.buckets.first(where: { $0.id == "系统" })?.milliseconds, 60 * 60_000)
        XCTAssertEqual(result.totalMilliseconds, 180 * 60_000)
    }

    func testNotionWinsOverOtherSubscriptions() {
        let result = PlannedTimeStats.calculate(blocks: [
            block("system", 9 * 60, 11 * 60, bucket: "系统", priority: .subscription),
            block("notion", 10 * 60, 12 * 60, bucket: "Notion", priority: .notion)
        ])
        XCTAssertEqual(result.buckets.first(where: { $0.id == "Notion" })?.milliseconds, 120 * 60_000)
        XCTAssertEqual(result.buckets.first(where: { $0.id == "系统" })?.milliseconds, 60 * 60_000)
    }

    func testSameCategoryCombinesAcrossSourcesWithoutDoubleCounting() {
        let result = PlannedTimeStats.calculate(blocks: [
            block("system", 8 * 60, 10 * 60, bucket: "工作", priority: .subscription),
            block("plan", 9 * 60, 11 * 60, bucket: "工作", priority: .directPlan)
        ])
        XCTAssertEqual(result.buckets.count, 1)
        XCTAssertEqual(result.buckets[0].milliseconds, 180 * 60_000)
    }

    func testRangesAreClampedToOneDay() {
        let result = PlannedTimeStats.calculate(blocks: [
            block("wide", -30, 1_500, bucket: "全天", priority: .directPlan)
        ])
        XCTAssertEqual(result.totalMilliseconds, 1_440 * 60_000)
    }

    func testExcludedActualAndPlannedRangesAreUnionedOnce() {
        let result = PlannedTimeStats.calculate(
            blocks: [
                block("work", 0, 24 * 60, bucket: "工作", priority: .directPlan)
            ],
            excluding: [
                .init(startMin: 22 * 60, endMin: 24 * 60), // actual sleep
                .init(startMin: 21 * 60, endMin: 23 * 60)  // planned sleep
            ]
        )

        XCTAssertEqual(result.excludedMilliseconds, 3 * 60 * 60_000)
        XCTAssertEqual(result.availableMilliseconds, 21 * 60 * 60_000)
        XCTAssertEqual(result.totalMilliseconds, 21 * 60 * 60_000)
    }

    func testExcludedRangeAlsoRemovesOverlappingPlannedWork() {
        let result = PlannedTimeStats.calculate(
            blocks: [
                block("work", 9 * 60, 11 * 60, bucket: "工作", priority: .directPlan)
            ],
            excluding: [.init(startMin: 8 * 60, endMin: 10 * 60)]
        )

        XCTAssertEqual(result.buckets.first?.milliseconds, 60 * 60_000)
        XCTAssertEqual(result.totalMilliseconds, 60 * 60_000)
    }
}
