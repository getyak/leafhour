import XCTest
@testable import LeafhourCore

final class PageTurnDecisionTests: XCTestCase {
    func testTheWebReproReturnsAfterALongDragAndQuickPullback() {
        XCTAssertFalse(PageTurnDecision.shouldCommit(distance: 300, width: 390, velocity: -400, ended: true))
        XCTAssertFalse(PageTurnDecision.shouldCommit(distance: 320, width: 390, velocity: -200, ended: true))
        XCTAssertFalse(PageTurnDecision.shouldCommit(distance: 300, width: 390, velocity: -400, ended: false))
    }

    func testACommitNeedsDistanceOrAFlickAndRejectsCancelledZeroAndShortGestures() {
        XCTAssertTrue(PageTurnDecision.shouldCommit(distance: 110, width: 390, velocity: 0, ended: true))
        XCTAssertTrue(PageTurnDecision.shouldCommit(distance: 80, width: 390, velocity: 1600, ended: true))
        XCTAssertFalse(PageTurnDecision.shouldCommit(distance: 80, width: 390, velocity: 100, ended: true))
        XCTAssertFalse(PageTurnDecision.shouldCommit(distance: 15, width: 390, velocity: 900, ended: true))
        XCTAssertFalse(PageTurnDecision.shouldCommit(distance: 300, width: 390, velocity: 400, ended: false))
        XCTAssertFalse(PageTurnDecision.shouldCommit(distance: .nan, width: 390, velocity: 0, ended: true))
    }

    func testTheThresholdScalesWithWidthButNeverDropsBelowFortyPoints() {
        XCTAssertEqual(PageTurnDecision.commitDistance(for: 100), 40)
        XCTAssertEqual(PageTurnDecision.commitDistance(for: 390), 109.2, accuracy: 0.0001)
        XCTAssertEqual(PageTurnDecision.commitDistance(for: .nan), 40)
    }
}
