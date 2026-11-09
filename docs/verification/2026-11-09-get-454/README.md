# GET-454 — pull up a voice question

Issue: https://linear.app/getyak/issue/GET-454

Paged text and fitted PDF use one native upward-pan owner from the lower reading body. The drawer tracks the finger above an unchanged page. A short pull or reversal does not request microphone access. A committed pull opens a latched capture: releasing continues recording; explicit Send retains the original and transcript exactly once. Only the top handle owns dismissal; transcript scrolling remains independent. Existing hold-to-send/up-to-cancel behavior is retained.

The gesture snapshots native source/layout ownership. Root freezes the quote, book and owner before permission or network work, and rechecks the active local credential, source and both navigation identities after the actor hop. Foreground permission intent is retained only for a latched preparing take; cancellation, source change and real background revoke it. Interrupted recording retains its original without sending; an explicit Send keeps its intent through finalization. The drawer distinguishes retaining from sending and offers Continue Reading after Send. Recorder callbacks and audio leases retain their own identity.

## Verification ledger

Synthetic records and generated silent audio only. No private source, real microphone, external provider invocation or account mutation was used.

- 95 App tests passed in the final broad focused run, including voice intent/ownership, existing audio leases, gesture registration/arbitration, and keyboard/layout stability. An additional UIKit-onset case covers zero and -2.333pt initial translation and rejects a fast 35pt fling.
- Four of five native UI tests passed in that run: old held send/cancel, new short pull/cancel/page invariance, and an already-open drawer rotating at maximum Dynamic Type with actual AX labels, reachable 44pt controls and cancellation. The explicit-send test initially tapped the underlying native reader while final recognition was still running: native AX existence did not prove the overlay had closed. It now waits for the capture control to disappear; the focused corrected test passed, including exactly one retained voice message in Chat.
- Five Core state tests passed. Subsequent focused runs passed real PDF pull/cancel with an unchanged rendered page, real PDFKit pinch/zoom followed by a zoomed pan with no voice drawer, and unchanged native continuous scrolling. The small iPhone SE device-pool run passed maximum Dynamic Type, continued recording after rotation, actual AX labels and reachable controls. Its first attempt stopped in library search because the keyboard used the Search accessibility identifier rather than the Chinese label; the helper now submits either observed label/identifier.
- PDF trace also identified a genuine recognizer dependency issue: a single-finger pinch remains possible, so waiting for its failure deferred the complete AI pan until finger lift (began/ended at dy=0). Pinch is now allowed simultaneously only inside the same reader; a second contact revokes the one-finger AI owner. Long press/double tap retain their failure priority. Eleven native gesture tests and actual PDF UI passed after the change. A successful build or direct state test alone is not presented as UIKit acceptance.

## Failures that changed the implementation or verification

The first build failed in two new test fixtures: missing OfflineLibrary device scope and an attempt to write a read-only Reduce Motion environment key. These were corrected; no Reduce Motion runtime success is inferred from removing that invalid injection.

Actual UIKit then rejected every upward pan. A bounded synthetic trace showed shouldBegin at dy=0 and -2.333pt with current source ownership, so an extra 8pt startup condition permanently failed before the root callback. Initial direction now uses the real pan velocity when translation is too small; opening still requires the real 72pt distance, 56pt hysteresis and no >18pt reversal. The same native short/open/cancel path passed after this source fix. Retries alone were not treated as a fix.

Three hosted AX lookups failed: the new drawer test and two pre-existing capture refinements returned no public AX elements, even with windowScene attached and accessibilityElements inspected. No private AX enabling or fabricated/skip result was added. Host tests now assert actual frame, keyboard dismissal and layout stability; actual label, 44pt hit area and tap cancellation live in external XCUITest. This separates geometry regression from UI action verification. The former combined keyboard-dismissal-plus-virtual-AX-activation assertion and real VoiceOver activation remain unverified as a combination.

## Integrated batch and small-screen follow-up

The final stacked source includes GET-431 and GET-435 plus the already merged GET-458/459/460/461. The Compact iPhone run executed 184 App tests: 183 passed and one explicitly skipped for an unavailable private archive. Both voice UI flows passed, including exactly one synthetic original after explicit Send and maximum Dynamic Type across rotation. The additional excerpt UI initially failed: `isHittable` reported a theme below the fixed export bar as tappable. Targeting the named scroll view alone did not fix it. The test now scrolls until the whole control is between the actual foreground navigation bar and fixed export control before tapping. The corrected share flow passed, including actual theme selection and clipboard text/image.

Manual screenshot inspection also caught the elapsed timer wrapping as `00:0` / `2` at maximum type. Only its real five-character elapsed value now keeps its horizontal ideal width; status text can still wrap. The follow-up passed two drawer App tests and both Compact UI tests. The elapsed-time frame regression and inspected portrait/landscape screenshots confirm a complete single-line timer, with both 44pt actions reachable.

Release metadata is prepared as 0.3.0 following the trusted Apple VALID 0.2.0 build 110. All 135 selected release-policy and exact-source/version contract tests passed. This is preparation, not an upload receipt.

Pinned raw follow-up results: `integration-compact.xcresult` and `compact-visible-controls.xcresult`. Some earlier default Xcode `Logs/Test` results were automatically expired by later test runs; their retained logs and exported attachments remain, and no claim is made that every earlier raw bundle survives. Subsequent runs use explicit result paths outside DerivedData.

![Synthetic compact portrait at maximum type](images/compact-portrait-maximum-type.png)
![Synthetic compact landscape at maximum type](images/compact-landscape-maximum-type.png)
![Synthetic explicit-send response](images/compact-explicit-send.png)
![Synthetic share controls above the fixed export button](images/compact-share-controls.png)

## Independent review

Three requested implementation roles handled gesture, motion and voice state. A separate reviewer inspected the integrated contract, UIKit-onset and pinch fixes, merged Xcode target membership, and final timer/visible-control corrections. No remaining confirmed P0/P1/P2 was identified in those reviews. Confirmed issues were fixed: immediate owner/navigation revalidation after the credential actor hop, misleading Cancel after explicit Send, and retain-only finalization being labeled Sending.

Static contract rubric: engineering boundaries 40, state/ownership 30, verifiability 20, maintainability 10; interaction semantics 40, stable/reversible page 30, reachability 20, feedback 10. Gesture 96/96, drawer 96/96, voice 97/96 (engineering/interaction implementation). These scores describe code against the approved contract, not a physical-device usability score or substitute for the observed failed UIKit test.

## Remaining acceptance

Physical first word, real first-permission interruption, haptics, accidental-gesture rate, VoiceOver, runtime Reduce Motion, PDF pinch arbitration and long-transcript scrolling on hardware remain separate. The ImageRenderer geometry probes omit some scroll-backed content and are not offered as readability evidence. Actual Simulator screenshots are used for visual acceptance; output bitmap dimensions alone do not prove internal content visibility. Apple VALID, tester availability and an update without uninstalling are later delivery states, not local-test results.

Logs, trace and result identifiers are retained under the registered GET-454 artifact and copied to ~/.local/share/leafhour-reading-evidence/get-454-20261109/ before cleanup. All published images are explicitly synthetic.
