import XCTest
@testable import LeafhourCore

final class ReaderAIPullStateTests: XCTestCase {
    func testRequiresDistanceAndReleaseRatherThanAShortFling() {
        var state = ReaderAIPullState()
        state.begin(eligible: true)
        XCTAssertEqual(state.change(up: 71.9, across: 0).isArmed, false)
        XCTAssertFalse(state.end())
        XCTAssertEqual(state.visual, .idle)
        state.begin(eligible: true)
        XCTAssertTrue(state.change(up: 72, across: 0).isArmed)
        XCTAssertTrue(state.end())
        XCTAssertFalse(state.end(), "A touch can commit only once")
    }

    func testHysteresisDoesNotChatterAndADeliberateReversalCannotRearm() {
        var state = ReaderAIPullState()
        state.begin(eligible: true)
        _ = state.change(up: 72, across: 0)
        XCTAssertTrue(state.change(up: 56, across: 0).isArmed)
        XCTAssertFalse(state.change(up: 55, across: 0).isArmed)
        XCTAssertTrue(state.change(up: 76, across: 0).isArmed)
        XCTAssertEqual(state.change(up: 57, across: 0), .idle)
        XCTAssertEqual(state.change(up: 150, across: 0), .idle)
        XCTAssertFalse(state.end())
    }

    func testDownwardDiagonalNonfiniteAndIneligibleTouchesCannotCommit() {
        for (up, across) in [(-1.0, 0.0), (40, 40), (.infinity, 0), (80, .nan)] {
            var state = ReaderAIPullState(); state.begin(eligible: true)
            XCTAssertEqual(state.change(up: up, across: across), .idle)
            XCTAssertFalse(state.end())
        }
        var state = ReaderAIPullState(); state.begin(eligible: false)
        XCTAssertEqual(state.change(up: 100, across: 0), .idle)
        XCTAssertFalse(state.end())
    }

    func testCancelDiscardsTheWholeTouchUntilANewBegin() {
        var state = ReaderAIPullState(); state.begin(eligible: true)
        _ = state.change(up: 90, across: 0); state.cancel()
        XCTAssertEqual(state.change(up: 120, across: 0), .idle)
        XCTAssertFalse(state.end())
        state.begin(eligible: true)
        XCTAssertEqual(state.change(up: 30, across: 1), ReaderAIPullVisual(distance: 30, isArmed: false, isTracking: true))
    }

    func testReleaseVelocityIsRealPresentationDataAndCannotOverrideDistance() {
        var state = ReaderAIPullState(); state.begin(eligible: true)
        let short = state.change(up: 20, across: 0, velocity: 3_000)
        XCTAssertEqual(short.velocity, 3_000); XCTAssertFalse(short.isArmed); XCTAssertFalse(state.end())
        XCTAssertEqual(ReaderAIPullVisual(distance: 20, isArmed: false, isTracking: false, velocity: .nan).velocity, 0)
    }
}
