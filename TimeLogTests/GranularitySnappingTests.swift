import XCTest

final class GranularitySnappingTests: XCTestCase {
    func testSnapsToNearestGranularityMultiple() {
        XCTAssertEqual(GranularitySnapping.snap(minute: 7, granularity: 5), 5)
        XCTAssertEqual(GranularitySnapping.snap(minute: 8, granularity: 5), 10)
        XCTAssertEqual(GranularitySnapping.snap(minute: 22, granularity: 15), 15)
    }

    func testClampsToDayBounds() {
        XCTAssertEqual(GranularitySnapping.snap(minute: -5, granularity: 15), 0)
        XCTAssertEqual(GranularitySnapping.snap(minute: 1450, granularity: 15), 1440)
    }
}
