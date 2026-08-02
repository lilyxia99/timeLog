import XCTest

final class PlanOverwriteImpactTests: XCTestCase {
    private func candidate(
        _ start: Int, _ end: Int, recurring: Bool = false
    ) -> PlanOverwriteImpact.Candidate {
        .init(id: UUID(), startMin: start, endMin: end, isRecurring: recurring)
    }

    func testAPlanFullyInsideTheNewRangeIsDestroyed() {
        let inside = candidate(560, 580)
        let result = PlanOverwriteImpact.destroyed(among: [inside], startMin: 540, endMin: 600)
        XCTAssertEqual(result, [inside])
    }

    func testAnExactlyMatchingPlanIsDestroyed() {
        let exact = candidate(540, 600)
        XCTAssertEqual(
            PlanOverwriteImpact.destroyed(among: [exact], startMin: 540, endMin: 600),
            [exact]
        )
    }

    func testPartiallyOverlappingPlansAreOnlyTrimmed() {
        let leading = candidate(500, 560)
        let trailing = candidate(580, 660)
        XCTAssertTrue(
            PlanOverwriteImpact.destroyed(among: [leading, trailing], startMin: 540, endMin: 600).isEmpty,
            "these survive as trimmed blocks, so they need no warning"
        )
    }

    func testAPlanSpanningTheWholeRangeIsOnlySplit() {
        let spanning = candidate(400, 800)
        XCTAssertTrue(
            PlanOverwriteImpact.destroyed(among: [spanning], startMin: 540, endMin: 600).isEmpty
        )
    }

    func testOnlyRecurringDestroyedPlansAreFlagged() {
        let oneOff = candidate(550, 560)
        let repeating = candidate(565, 575, recurring: true)
        let flagged = PlanOverwriteImpact.destroyedRecurring(
            among: [oneOff, repeating], startMin: 540, endMin: 600
        )
        XCTAssertEqual(flagged, [repeating], "only a recurring todo takes history with it")
    }

    func testARecurringPlanThatIsMerelyTrimmedIsNotFlagged() {
        let trimmed = candidate(500, 560, recurring: true)
        XCTAssertTrue(
            PlanOverwriteImpact.destroyedRecurring(among: [trimmed], startMin: 540, endMin: 600).isEmpty
        )
    }

    func testNothingOverlappingMeansNothingFlagged() {
        XCTAssertTrue(
            PlanOverwriteImpact.destroyedRecurring(among: [], startMin: 540, endMin: 600).isEmpty
        )
    }
}
