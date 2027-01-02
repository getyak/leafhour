# Page-turn reversal verification (Web, iOS, Mac)

Reproduction base: `origin/main` `2946325d27fa126b8e1d235f305a4bc2ba049e08`; follow-up evidence on `main` `2317b7ab`.

## Shared decision

All three platforms now use the same release rule (`app/reader-page-turn.mjs`, `apps/ios/LeafhourCore/Sources/LeafhourCore/PageTurnDecision.swift`):

- `ended` only; `distance >= 16` (points/CSS px)
- `velocity > -180` (points/CSS px per second, signed toward the proposed direction); a quicker reversal at release cancels even after a long drag
- commit if `distance >= max(40, 0.28 * pageWidth)` or `velocity > 500`

Web computes the decision from pointer displacement and release velocity in CSS pixels, commits once at release, and animates only the inert paper copy. Mac computes it in the shared `PageTurnSwipeState` on `.ended`; iOS uses the shared human-readable Swift rule for both the interactive preview and the reduce-motion/no-animation/preview-failure fallback.

## Six classes x 50 per platform

The replay classes are light flick, pullback, consecutive turns, cross-chapter, active selection, and reduced motion. The canonical pullback is 390pt wide: drag 320px, pull back 20px in the final 50ms, release 5ms later.

### Web

- Unit/replay suites: `node --test tests/reader-page-turn.test.mjs tests/reader-page-surface.test.mjs tests/reader-page-replay.test.mjs tests/reader-page-inputs.test.mjs tests/reader-pagination.test.mjs` — all pass.
- Browser replay (`tools/verify-page-turn-browser.mjs`, Chrome 390x700, fixture 840 elements / 47,580 characters, inside the 1,200/48,000 snapshot budget): 300/300 page-order + progress runs passed; mis-turns 0, duplicate submits 0, cancel writes 0; 0 generic reading-input writes during page gestures.
- First-frame latency, 60 samples over the animated paper path: P50 22.1ms, P95 31.3ms, max 31.7ms; all samples rendered a `.paper-turn-layer`; 60 commits produced 60 progress receipts. (Headless Chrome channel on the shared Mac mini; 60Hz rAF, 390x700.)
- Recording/receipt alignment: `web-page-turn.webm` shows the in-page HUD with monotonic `performance.now()` time, active class, page, commit count and progress count from the same run whose events and receipt timestamps are in `web-page-turn-timeline.json`; `web-page-turn-metrics.json` contains the machine-readable replay/latency result. The pullback and selection pauses leave commits/progress unchanged; selection survives; reduced motion uses the same decision path.
- Reproduce: `LEAFHOUR_PLAYWRIGHT_MODULE=/path/to/playwright-core/index.mjs node tools/verify-page-turn-browser.mjs <output-directory>`.

### iOS

- `xcodebuild test -project apps/ios/Leafhour.xcodeproj -scheme Leafhour -destination 'platform=iOS Simulator,id=<iPhone 17 Pro, iOS 26.5>' -only-testing:LeafhourAppTests/ReaderPaginationTests` (the final local run used `test-without-building` after Xcode 27.3's build prune stalled) — 56/56 tests pass, 0 failures; raw output is preserved in `ios-reader-pagination.log`, including `testPageTurnReplaySixClassesFiftyTimesMatchesOrderAndProgress` (300/300), `testLongDragPullbackCancelsForPreviewReducedMotionAndNoAnimationPaths`, `testPreviewAndFallbackCommitTheSameDeliberateDragAndFlickOnce`, and `testDragInputToFirstInteractiveFrameStaysWithinBudget`.
- Measured drag input to first interactive frame: P95 `32.54ms` over 50 samples on an iOS 26.5 Simulator (slide preview path); the test asserts P95 <= 50ms and attaches all samples as JSON. Physical-device timing remains untested.

### Mac

- Shared `PageTurnSwipeState` replay: `swift test --package-path apps/ios/LeafhourCore --filter 'PageTurn(Decision|Swipe)Tests'` — 6/6 tests pass, including 300/300 pullback/consecutive/cross-chapter/selection/reduced-motion swipe runs with zero mis-turns, duplicates and cancel writes.
- Mac target tests (`swift test --package-path apps/macos --filter DesktopPagePlanTests`) — 22/22 pass, including the swipe decision, six-class 300-run replay, real selection gating, and native paper-turn performance tests. `testActiveSelectionBlocksPageTurnAndClearingItRestoresTheGesture` selects text in a real `DesktopProseTextView`, drives `DesktopReaderInput.blocksPageTurn` and `DesktopPageGestureRouter`, and verifies a blocked drag commits nothing while keeping the selection and clearing the selection restores the turn. The performance test measures 50 input-to-first-frame runs at 1000x680 through `DesktopPaperTurn.prepare/reveal/start` (real window snapshots + display link); P95 was `4.74ms`–`6.10ms` on local runs. The full Mac package suite passed 150 tests (2 skipped, 0 failures).
- The Mac host has system Reduce Motion enabled, so the full SwiftUI page path resolves to `.instant`; the component latency test drives the native paper path directly. Full-app Mac screen recording is not included.

## Not covered

- Physical-device frame timing and audio/VoiceOver recordings on iOS and Mac.
- Full-app Mac SwiftUI input-to-first-frame timing and screen recording under an enabled Reduce Motion host; the native paper component and shared state machine were measured directly.
- Server-side persistence latency; timestamps in the Web timeline are local event/progress receipt times.
