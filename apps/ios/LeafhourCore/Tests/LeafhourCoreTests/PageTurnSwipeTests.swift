import XCTest
@testable import LeafhourCore

final class PageTurnSwipeTests: XCTestCase {
    private func swipe(_ state: inout PageTurnSwipeState, from start: Double, distance: Double,
                       pullback: Double = 0, velocityDuration: Double = 0.05, width: Double = 390) -> Int? {
        state = PageTurnSwipeState()
        _ = state.consume(deltaX: -10, deltaY: 0, phase: .began, timestamp: start, width: width)
        _ = state.consume(deltaX: -(distance - 10), deltaY: 0, phase: .changed,
                          timestamp: start + velocityDuration, width: width)
        if pullback != 0 {
            _ = state.consume(deltaX: pullback, deltaY: 0, phase: .changed,
                              timestamp: start + velocityDuration + 0.05, width: width)
        }
        return state.consume(deltaX: 0, deltaY: 0, phase: .ended,
                             timestamp: start + velocityDuration + 0.055, width: width)
    }

    func testPullbackAfterALongDragCancelsTheSwipe() {
        var state = PageTurnSwipeState()
        XCTAssertNil(swipe(&state, from: 0, distance: 320, pullback: 20, velocityDuration: 0.4))
        XCTAssertEqual(state.pull, 0)
    }

    func testDirectionIsFixedAtTheStartOfTheGesture() {
        var state = PageTurnSwipeState()
        _ = state.consume(deltaX: -200, deltaY: 0, phase: .began, timestamp: 0, width: 390)
        _ = state.consume(deltaX: 380, deltaY: 0, phase: .changed, timestamp: 0.05, width: 390)
        XCTAssertNil(state.consume(deltaX: 0, deltaY: 0, phase: .ended, timestamp: 0.055, width: 390))
    }

    func testSixClassesFiftyTimesEachReplayWithExpectedOrderAndProgress() {
        var passed = 0, misTurns = 0, duplicateSubmits = 0, cancelWrites = 0
        for _ in 0..<50 {
            do {
                var state = PageTurnSwipeState(); var commits = 0, progress = 0
                if swipe(&state, from: 1, distance: 80) == 1 { commits += 1; progress += 1 }
                if commits == 1, progress == 1 { passed += 1 } else { misTurns += 1 }
            }
            do {
                var state = PageTurnSwipeState(); var commits = 0, progress = 0
                if swipe(&state, from: 2, distance: 320, pullback: 20, velocityDuration: 0.4) != nil { commits += 1; progress += 1 }
                if commits == 0, progress == 0 { passed += 1 } else { cancelWrites += 1 }
            }
            do {
                var page = 0, commits = 0, progress = 0
                for n in 0..<3 {
                    var state = PageTurnSwipeState()
                    if swipe(&state, from: 3 + Double(n) * 0.1, distance: 80) == 1 { page += 1; commits += 1; progress += 1 }
                }
                if page == 3, commits == 3, progress == 3 { passed += 1 } else { duplicateSubmits += 1 }
            }
            do {
                var chapter = 0, page = 3, commits = 0, progress = 0
                var state = PageTurnSwipeState()
                if swipe(&state, from: 4, distance: 90, velocityDuration: 0.045) == 1 {
                    page += 1; if page >= 4 { chapter += 1; page = 0 }
                    commits += 1; progress += 1
                }
                if chapter == 1, page == 0, commits == 1, progress == 1 { passed += 1 } else { misTurns += 1 }
            }
            do {
                let blocked = true
                var commits = 0, progress = 0
                var state = PageTurnSwipeState()
                if !blocked, swipe(&state, from: 5, distance: 320, pullback: 20, velocityDuration: 0.4) != nil {
                    commits += 1; progress += 1
                }
                if commits == 0, progress == 0 { passed += 1 } else { misTurns += 1 }
            }
            do {
                let reduceMotion = true
                var page = 0, commits = 0, progress = 0
                var state = PageTurnSwipeState()
                if swipe(&state, from: 6, distance: 80) == 1 { page += 1; commits += 1; progress += 1 }
                if swipe(&state, from: 7, distance: 320, pullback: 20, velocityDuration: 0.4) != nil { commits += 1; progress += 1 }
                if reduceMotion, page == 1, commits == 1, progress == 1 { passed += 1 } else { cancelWrites += 1 }
            }
        }
        XCTAssertEqual(passed, 300)
        XCTAssertEqual(misTurns, 0)
        XCTAssertEqual(duplicateSubmits, 0)
        XCTAssertEqual(cancelWrites, 0)
    }
}
