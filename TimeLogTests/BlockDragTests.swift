import XCTest

final class BlockDragTests: XCTestCase {
    func testSnapDeltaRoundsToGranularity() {
        XCTAssertEqual(BlockDrag.snapDelta(7, granularity: 15), 0)
        XCTAssertEqual(BlockDrag.snapDelta(8, granularity: 15), 15)
        XCTAssertEqual(BlockDrag.snapDelta(-8, granularity: 15), -15)
        XCTAssertEqual(BlockDrag.snapDelta(22, granularity: 10), 20)
    }

    func testMoveShiftsBothEndsPreservingDuration() {
        let r = BlockDrag.apply(mode: .move, origStart: 540, origEnd: 600, delta: 30, granularity: 15)
        XCTAssertEqual(r.startMin, 570)
        XCTAssertEqual(r.endMin, 630)
    }

    func testMoveClampsAtDayStart() {
        let r = BlockDrag.apply(mode: .move, origStart: 30, origEnd: 90, delta: -60, granularity: 15)
        XCTAssertEqual(r.startMin, 0)
        XCTAssertEqual(r.endMin, 60, "duration preserved after clamping")
    }

    func testMoveClampsAtDayEnd() {
        let r = BlockDrag.apply(mode: .move, origStart: 1380, origEnd: 1440, delta: 120, granularity: 15)
        XCTAssertEqual(r.startMin, 1380)
        XCTAssertEqual(r.endMin, 1440)
    }

    func testResizeStartMovesOnlyStart() {
        let r = BlockDrag.apply(mode: .resizeStart, origStart: 540, origEnd: 600, delta: -30, granularity: 15)
        XCTAssertEqual(r.startMin, 510)
        XCTAssertEqual(r.endMin, 600)
    }

    func testResizeStartCannotCrossEnd() {
        let r = BlockDrag.apply(mode: .resizeStart, origStart: 540, origEnd: 600, delta: 120, granularity: 15)
        XCTAssertEqual(r.startMin, 585, "clamped to end - granularity")
        XCTAssertEqual(r.endMin, 600)
    }

    func testResizeEndMovesOnlyEnd() {
        let r = BlockDrag.apply(mode: .resizeEnd, origStart: 540, origEnd: 600, delta: 45, granularity: 15)
        XCTAssertEqual(r.startMin, 540)
        XCTAssertEqual(r.endMin, 645)
    }

    func testResizeEdgesCanCrossHourRowsInEitherDirection() {
        let earlier = BlockDrag.apply(
            mode: .resizeStart,
            origStart: 10 * 60 + 15,
            origEnd: 11 * 60,
            delta: -30,
            granularity: 15
        )
        XCTAssertEqual(earlier.startMin, 9 * 60 + 45)
        XCTAssertEqual(earlier.endMin, 11 * 60)

        let later = BlockDrag.apply(
            mode: .resizeEnd,
            origStart: 10 * 60,
            origEnd: 10 * 60 + 45,
            delta: 30,
            granularity: 15
        )
        XCTAssertEqual(later.startMin, 10 * 60)
        XCTAssertEqual(later.endMin, 11 * 60 + 15)
    }

    func testResizeEndCannotCrossStart() {
        let r = BlockDrag.apply(mode: .resizeEnd, origStart: 540, origEnd: 600, delta: -120, granularity: 15)
        XCTAssertEqual(r.startMin, 540)
        XCTAssertEqual(r.endMin, 555, "clamped to start + granularity")
    }
}
