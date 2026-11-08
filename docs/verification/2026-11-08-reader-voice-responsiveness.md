# Reader navigation, listening latency and held voice capture

Historical baseline record for PR #349. The later [ordinary voice Chat design](../superpowers/specs/2026-11-08-voice-chat-island.md) supersedes the release/finalization UI described here: releasing now closes the capture bar and submits asynchronously; the historical cancellation-during-finalization UI test below is no longer a current acceptance claim. Earlier results remain recorded without retroactively reclassifying them.

Date: 2026-11-08. Baseline: `7bc78e1c`. All local runtime books, transcripts and audio in this record are synthetic. No real account, uploaded novel, paid model call or production deployment was used for local acceptance.

## Root cause and resulting behavior

The baseline native recording reproduced the same large white ellipse shown in the report. The bottom bar applied interactive glass to a container of several buttons. The final design retains its glass shell with interaction disabled and supplies bounded neutral feedback for each button. Standard Button routing and drag-out cancellation remain. Pressed controls now retain the quiet navigation controls through a hold and restart the idle interval on release.

The listening chapter search evaluated its optional target inside every `chapters.first` predicate. Resolving that target could rebuild the saved listening paragraph, hash its text and tokenize its sentences. A saved position near the end of a large book therefore repeated the same work per chapter. Hidden listening modifiers also resolved the projection key during reading-state updates and local saves. A one-second main-thread sample captured `body → projectionKey → chapter.first → idleResumePosition → hasResumePosition → ReaderSpeechContent → sentenceRanges`.

The replacement projection snapshots a cheap source-bound request, resolves its target once, prepares the selected chapter off the main actor and reuses a matching completed result. Superseded/cancelled workers cannot publish. A hidden player constructs no transcript modifiers. Actions that need the new projection wait for that projection; pause remains available. Reader exit stops foreground work before waiting for the existing durable state/time receipts. The persistence success gate remains intact.

Held voice capture now has a bottom bar with current recognition text, actual elapsed time, explicit cancel/send actions and live slide-to-cancel intent. Returning the finger restores send intent. Preparing release cancels; system interruption retains without automatically sending. Finalization remains cancellable until original ownership transfers. Generation checks protect the queued finish task, recognition callbacks and shared finalization timeout from an earlier recording. Failed capture exposes real recovered text in a stable editable field; it does not claim an original was saved. Ordinary Chat reuses the same presentation with its existing tap-to-record interaction.

[Design and alternatives](../superpowers/specs/2026-11-08-reader-voice-responsiveness-design.md) and [execution plan](../superpowers/plans/2026-11-08-reader-voice-responsiveness.md) record the boundaries.

## Verification

Xcode 26.4, iOS Simulator 26.4, existing Leafhour Navigation QA / iPhone 17 Pro; isolated DEBUG identity `org.leafhour.reader.voice.testing`. Native commands ran serially with two build jobs. The host's historical guard commands were absent; no simulator or user application was erased. Artifacts and complete xcresults remain under `/tmp/leafhour-reader-voice-20261108`.

- Core: 426 tests, 2 skipped for absent user-selected optional local samples, 0 failures.
- Native source/release contracts: 246 tests, 0 failures. Vendored dependency checks passed.
- Complete App tests: 471 tests, 2 skipped, 0 failures. The skipped checks require a selected private large source and a separately prepared public-artwork fixture; neither is silently counted as passed. The final nine-flow UI batch had 8 passes and one additional-route failure; the strengthened matrix is covered by the separately retained repetitions below. This is not an all-green-batch claim.
- The large synthetic fixture has 12,000 chapters and 288,000 passages. The actual start/seek benchmark describes 114,048,000 logical UTF-8 bytes; repeated immutable strings do not imply that much resident memory.
- UI timings include XCTest input and polling overhead. They are readiness upper bounds, not physical-device frame latency.
- Voice UI uses a DEBUG-only three-condition-gated synthetic recorder, marked visibly as synthetic. It verifies the actual capture adapter, gestures and ownership. Its six-second finalization interval exists to let the test exercise explicit cancellation; real Speech retains its existing three-second final-result bound. It is not a microphone/provider accuracy measurement.

## Rejected candidates and test repairs

The first baseline UI runner disconnected before app launch; it is retained as an environment failure. The next baseline UI flow passed on the same simulator, while its recording exposed the white flash. The pathological saved-paragraph RED test was interrupted after a main-thread sample confirmed repeated tokenization; that interrupted run is not a pass.

The first complete App run had 470 tests, 2 skipped and 8 failed assertions: 3 came from a new fixture that omitted its explicit Chinese target language; 5 were the two already documented obsolete bookmark assertions from [the preceding baseline audit](2026-11-07-reader-navigation-repair.md). The fixture now declares its actual language. The bookmark tests now assert the current page/screen vocabulary and reject the two real paragraph status ranges as author quotes. Original source anchors, Unicode offsets, opacity and spacing remain checked, with a separate formatted Markdown source test added. No product rendering was changed to satisfy old assertions.

The first nine-flow UI candidate had eight passes and one hold failure: the quiet idle timer hid a control during its hold. Actual video also rejected the voice bar's overly tall ordinary-size layout despite its functional tests passing. The final candidate adds pressed-control retention and measures the bar's ideal height, with a normal-size height bound and a hold regression longer than both reading/listening idle intervals. AX5 landscape capture, failure recovery and clearing/retyping use real native controls.

## Additional route observation

One matrix recording showed the directory open and then close, followed by additional listening/playback actions while the test was only querying directory entries. The recorded synthetic inputs were normal reading/contents taps, not a drag or an intended playback request. The route was not treated as a slow data load, and the existing timeout was not extended. Its root cause was not established from that recording.

The old matrix accepted `reader.exists`, which could also describe the retained hidden native text view. It now requires an enabled reader and the selected reading mode within the original two-second bound. Three consecutive runs passed on Navigation QA. The task's isolated DEBUG identity now fails closed without fixture opt-in rather than silently presenting a normal library model; a separate setup-only failure had shown an empty library before entering the flow.

A second existing simulator, Baseline QA, was booted without erasing it for independent repetitions. Opt-in, identity-gated unified logging records only control names, modes, close reasons and monotonic time. It permits comparing actual routes with test events without recording book text, account identities or credentials. All three independent repetitions passed. Each process recorded exactly the five expected reading/listening/contents button actions, two explicit close-button events and zero playback actions. Together with the first simulator, six consecutive matrix repetitions passed. These observations support the tested behavior; they are not a claim that an unexplained extra input has been causally fixed.

## Images

All image content is synthetic native runtime evidence. The voice frames visibly identify the synthetic words; they are not model-accuracy evidence. The normal capture frame is from a held recording, and the red frame is the real armed cancellation state. The navigation after-image is the stable native state after a held drag is cancelled; the entire hold also remains in the local recording.

| Surface | Evidence |
| --- | --- |
| Baseline full-bar flash | [Before](../../apps/ios/verification/2026-11-08-reader-voice/navigation-before.png) |
| Bounded navigation after held cancellation | [After](../../apps/ios/verification/2026-11-08-reader-voice/navigation-after.png) |
| Actual capture adapter, live words | [Recording](../../apps/ios/verification/2026-11-08-reader-voice/voice-recording.webp) |
| Slide armed before release | [Cancel intent](../../apps/ios/verification/2026-11-08-reader-voice/voice-cancel-armed.webp) |
| AX5 landscape capture | [Capture](../../apps/ios/verification/2026-11-08-reader-voice/voice-accessibility-landscape.webp) |
| AX5 landscape failed capture | [Recovery](../../apps/ios/verification/2026-11-08-reader-voice/voice-error-accessibility-landscape.webp) |
| Cleared and rewritten recovery draft | [Editor](../../apps/ios/verification/2026-11-08-reader-voice/voice-recovered-draft.webp) |

## Independent engineering and interaction review

A separate read-only agent reviewed the implementation and actual images. Its findings led to generation checks before queued finalization/shared timeout mutation, stable recovery editing, constrained AX5 recovery layout, compact ordinary capture height and held-navigation retention. No open newly established source blocker remains.

| Requested flow | Engineering / 100 | Interaction / 100 |
| --- | ---: | ---: |
| Navigation press feedback | 96 | 97 |
| Cold listening-page switch | 97 | 96 |
| Return to the shelf | 98 | 97 |
| Held voice capture | 97 | 96 |

These are scoped review judgments against the design rubric, not measured probabilities, whole-application certification or physical-device acceptance. Navigation's engineering score retains a deduction for the original unexplained extra-route observation. The raw failed batch remains recorded above. The final focused receipt passed both the 7.2-second held drag and the strengthened no-autoplay matrix (2 tests, 0 failures). In total the strengthened matrix has seven consecutive passes across two existing simulators. No product code changed after that receipt. [Machine-readable evidence and source hashes](../../apps/ios/verification/2026-11-08-reader-voice/evidence.json) bind these records to the reviewed inputs.

## Limits

First playback/start and seek retain the existing whole-book metadata scan; the initial measured main-thread costs were approximately 208/174 ms for the large synthetic fixture. The projection/exit improvement does not establish that every playback path has constant cost. The unprofiled history-ledger validation and warm shelf comparison were investigated but left unchanged; neither was established as the reported main-thread hotspot.

Local implementation/review, source merge, CI, TestFlight processing/distribution and physical-device acceptance are distinct. Physical microphone accuracy, real-device final words/audio interruptions and tactile quality remain unverified by synthetic UI evidence.
