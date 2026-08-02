import XCTest

final class LabelStackingTests: XCTestCase {
    func testLeavesAlreadySpacedLabelsAlone() {
        let result = LabelStacking.resolve([10, 40, 70], minSpacing: 16, bounds: 0...200)
        XCTAssertEqual(result, [10, 40, 70])
    }

    func testPushesOverlappingLabelsApart() {
        let result = LabelStacking.resolve([50, 52, 54], minSpacing: 16, bounds: 0...200)
        XCTAssertEqual(result, [50, 66, 82])
        assertSpacing(result, atLeast: 16)
    }

    func testRespectsUpperBoundByWalkingBackUp() {
        let result = LabelStacking.resolve([170, 172, 174], minSpacing: 16, bounds: 0...200)
        XCTAssertEqual(result.last, 200)
        assertSpacing(result, atLeast: 16)
        XCTAssertTrue(result.allSatisfy { $0 <= 200 })
    }

    func testRespectsLowerBound() {
        let result = LabelStacking.resolve([-30, -10, 5], minSpacing: 16, bounds: 0...200)
        XCTAssertEqual(result.first, 0)
        assertSpacing(result, atLeast: 16)
    }

    func testManyCrowdedLabelsAllStayInBoundsAndSeparated() {
        let desired: [CGFloat] = Array(repeating: 100, count: 8)
        let result = LabelStacking.resolve(desired, minSpacing: 14, bounds: 0...200)
        assertSpacing(result, atLeast: 14)
        XCTAssertTrue(result.allSatisfy { $0 >= 0 && $0 <= 200 }, "got \(result)")
    }

    func testEmptyInput() {
        XCTAssertTrue(LabelStacking.resolve([], minSpacing: 16, bounds: 0...200).isEmpty)
    }

    private func assertSpacing(_ values: [CGFloat], atLeast minSpacing: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        for i in 1..<values.count {
            XCTAssertGreaterThanOrEqual(
                values[i] - values[i - 1], minSpacing - 0.001,
                "labels \(i - 1) and \(i) overlap in \(values)", file: file, line: line
            )
        }
    }
}
