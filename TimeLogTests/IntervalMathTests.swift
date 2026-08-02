import XCTest

final class IntervalMathTests: XCTestCase {
    func testOverlapsDetectsTrueOverlap() {
        XCTAssertTrue(IntervalMath.overlaps((10, 20), (15, 25)))
        XCTAssertTrue(IntervalMath.overlaps((10, 20), (5, 15)))
        XCTAssertTrue(IntervalMath.overlaps((10, 20), (10, 20)))
    }

    func testOverlapsIsFalseForAdjacentOrDisjointRanges() {
        XCTAssertFalse(IntervalMath.overlaps((10, 20), (20, 30)), "half-open: touching at the boundary is not overlap")
        XCTAssertFalse(IntervalMath.overlaps((10, 20), (0, 10)))
        XCTAssertFalse(IntervalMath.overlaps((10, 20), (30, 40)))
    }

    func testGapsWithNoIntervalsReturnsWholeRange() {
        let gaps = IntervalMath.gaps(in: (0, 100), excluding: [])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps[0].start, 0)
        XCTAssertEqual(gaps[0].end, 100)
    }

    func testGapsWithFullyCoveringIntervalReturnsNothing() {
        let gaps = IntervalMath.gaps(in: (10, 20), excluding: [(0, 30)])
        XCTAssertTrue(gaps.isEmpty)
    }

    func testGapsBeforeAndAfterASingleInterval() {
        let gaps = IntervalMath.gaps(in: (0, 100), excluding: [(40, 60)])
        XCTAssertEqual(gaps.count, 2)
        XCTAssertEqual(gaps[0].start, 0)
        XCTAssertEqual(gaps[0].end, 40)
        XCTAssertEqual(gaps[1].start, 60)
        XCTAssertEqual(gaps[1].end, 100)
    }

    func testGapsBetweenMultipleIntervals() {
        let gaps = IntervalMath.gaps(in: (0, 100), excluding: [(10, 20), (50, 60), (80, 90)])
        XCTAssertEqual(gaps.map(\.start), [0, 20, 60, 90])
        XCTAssertEqual(gaps.map(\.end), [10, 50, 80, 100])
    }

    func testGapsIgnoresIntervalsOutsideRange() {
        let gaps = IntervalMath.gaps(in: (50, 60), excluding: [(0, 10), (200, 300)])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps[0].start, 50)
        XCTAssertEqual(gaps[0].end, 60)
    }

    func testGapsClampsPartiallyOverlappingIntervalsToRange() {
        let gaps = IntervalMath.gaps(in: (10, 20), excluding: [(0, 15), (18, 30)])
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps[0].start, 15)
        XCTAssertEqual(gaps[0].end, 18)
    }

    func testGapsHandlesOverlappingInputIntervals() {
        let gaps = IntervalMath.gaps(in: (0, 100), excluding: [(10, 30), (20, 40)])
        XCTAssertEqual(gaps.count, 2)
        XCTAssertEqual(gaps[0].start, 0)
        XCTAssertEqual(gaps[0].end, 10)
        XCTAssertEqual(gaps[1].start, 40)
        XCTAssertEqual(gaps[1].end, 100)
    }
}
