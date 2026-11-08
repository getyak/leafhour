# Ordinary reader voice Chat and listening island

Date: 2026-11-08. Public source baseline: `3eb38d8898038258a4e92b4e7f7d4a02b37a980c` (PR #349). This record supersedes that baseline's post-release capture/recovery presentation. Local books, spoken words, replies and audio used in native tests are synthetic; they do not establish microphone accuracy or actual model quality.

## Resulting interaction

Reader voice is ordinary asynchronous Chat input. Hold records; release closes the capture surface. Final recognition and durable audio retention continue in the background, then the user's words and original audio enter the existing conversation. There is no post-release cancellation/confirmation card or supplementary-text editor. Chat can open during final recognition. A voice entry opens at the latest messages without inserting the reading guide. The current reading position remains source context; only an explicitly selected excerpt is shown as a user quotation.

Microphone admission is independent of earlier AI execution. Released messages enter an account/book/version-bound durable outbox and submit serially with immutable IDs. Retain-only interruptions and missing recognition never imply consent to send. Failed submission stays recoverable as an ordinary message with an inline retry. An older unrecognized original cannot hide a newer saved answer. Originals remain retained.

History keeps its composer geometry while browsing. Touch tracking pauses automatic following before the pan competes with an incoming answer. The bottom target is the actual one-point end marker. Manual history browsing does not install a top size-change anchor. Native text selection remains enabled. The ordinary long-history boundary check also passed on the baseline; it did not reproduce every reported scrolling symptom, so this is not a claim that all device-specific scrolling failures were causally reproduced.

The compact island uses bounded symbols. Expanded book identity, elapsed time and playback actions are below the camera, with the timer width and type growth constrained. System media ownership and existing App Intents remain the playback path.

## Investigation and review

Before implementation, two native regressions failed with seven assertions: an outstanding answer disabled another recording; released voices became recovery drafts; the second question did not survive/send in order. Queue, original, composer and source tests subsequently passed.

Independent read-only review identified premature outbox removal, a missing drain after loading, a history-preparation race/duplicate preparation, and recovery bypassing source validation. Dedicated tests reproduced rejection/reload loss, waiting after loading, repeated submission of an already accepted ID and submission from an invalid book. Those four tests failed before their fixes and passed in the complete App test run. The history fetch now holds the same preparation lock as typed Chat. A server receipt is rechecked before preparing another request. Failed attempts pause automatic draining; explicit retries retain the message ID. Source verification gates restored work, while a previously verified frozen request can outlive its screen.

Later UI verification exposed a separate tap block during final recognition; the reader admitted Chat only when another capture could begin. That guard now protects active capture, while allowing Chat during final recognition. The UI regression failed with the previous guard and then passed after the change.

## Verification evidence

- Xcode 26.4 / iOS Simulator 26.4 / existing Leafhour Navigation QA (iPhone 17 Pro), isolated DEBUG identity `org.leafhour.reader.voice.testing`. Existing build outputs were reused with two build jobs; no simulator or user application was erased.
- Before the audio-handoff follow-up: **481 checks, 479 passed, 2 skipped, 0 failures**: 480 App tests (478 passed, 2 skipped) plus the strengthened voice Chat UI flow. The skipped cases need a selected private large source and a separately prepared public-artwork fixture. Final follow-up receipts are recorded below.
- The six-flow UI matrix passed all six UI cases: finite chat history/stable composer, slide cancellation, actual system island expansion, asynchronous Chat handoff, error recovery at accessibility size, and landscape release at accessibility size. That combined candidate bundle also contained a separate hosted-unit bootstrap failure and is **not** reported as a successful overall bundle. The final complete receipt above is overall Passed and repeats voice handoff with stronger on-screen geometry assertions.
- Native source/release/vendor and voice service contracts: **157 tests, 0 failures**. No hosted preview or new paid capacity was introduced.
- Authenticated read checks used only the designated test workspace, retrieving its credential from the macOS login Keychain in memory. Login/session matched the current Auth UUID; the canonical account-shelf route returned 200, and an absent random voice ID returned the expected voice-specific 404. No live book, note or voice was uploaded, and no live model request was sent.
- Baseline Apple receipt: **0.1.0 / 1.1.5**, exact source `3eb38d88`, upload COMPLETE / processing VALID, [Release iOS run](https://github.com/getyak/leafhour/actions/runs/42444609621). This is not proof of installation on the user's phone. The website's live release metadata remained `31535cb7` during inspection; native and web release states are separate.

An initial native test attempt failed to compile an async assertion; that assertion was corrected before recording the behavior RED result. One UI candidate briefly applied a View-only type modifier to `DynamicIsland`; it was moved into the expanded View before final compilation. The first six-flow UI candidate had five passes and the final-recognition tap failure. Another candidate passed the tap flow but lacked a stable live island after leaving the app: its setup had not required enabled playback or a playing receipt. The final test requires both before Home and captures expansion only after the actual system button is visible. These failed/candidate receipts remain separate from final evidence.

Cold hosted-unit attempts also tripped the existing isolated-app startup assertion before XCTest connected. Crash stacks identified `VideoAcceptanceFixture.makeModelIfRequested`, rather than a test assertion. Task-local `.xctestrun` files explicitly add `--get317-acceptance` to the unit host's `CommandLineArguments` and resolve `__TESTROOT__`. Later prelaunches still arrived before arguments/XCTest injection. The final dedicated DEBUG test identity therefore has a separate offline, unauthenticated bootstrap instead of trapping: an explicitly supplied client bypasses credential-store reads/persistence, its transport rejects every URL, and its network monitor is disabled. Two new tests verify the empty account/invalid fixture origin and blocking a real-service URL. Normal app identities and the GET-328 fence are unchanged. Repository schemes were not modified. Failed bootstrap receipts remain retained.

## Native screenshots

These are runtime screenshots, with synthetic books and speech. The expanded island was captured after its system Stop button became visible and hittable. The small island image is a crop of the full screenshot, with no compositing. The voice screenshot shows the actual user-message text and audio above the later synthetic answer, with neither a reading guide nor an implicit quotation.

- [Expanded island crop](../../apps/ios/verification/2026-11-08-voice-chat-island/island-expanded.webp) / [full native frame](../../apps/ios/verification/2026-11-08-voice-chat-island/island-expanded-full.webp).
- [Voice as an ordinary Chat message](../../apps/ios/verification/2026-11-08-voice-chat-island/voice-chat.webp).
- [History at its real end with stable composer](../../apps/ios/verification/2026-11-08-voice-chat-island/chat-bottom.webp).
- [Source hashes and scoped receipts](../../apps/ios/verification/2026-11-08-voice-chat-island/evidence.json).

All local logs and xcresults are retained under `/tmp/leafhour-voice-chat-20261108`. Synthetic recognition uses an intentionally slow final-result fixture to verify the asynchronous handoff; it is not the real microphone or provider. Physical microphone recognition, device interruptions/tactile response and a physical camera-cutout check remain outside simulator acceptance.

## Delivery boundary

Source implementation, local verification, PR merge, exact-source CI, Apple processing, tester access and physical installation are distinct. Ordinary delivery follows the existing CI and TestFlight chain. Web publication is not manually bypassed, and this change does not add web microphone capture.

## Audio-session handoff follow-up

Allowing Chat during final recognition exposed a shared-audio lifetime edge that the synthetic microphone does not exercise: an old recorder's final cleanup could call `setActive(false)` after a new recorder/player had claimed the session. Apple documents that [deactivation stops running audio objects even when it returns an `isBusy` error](https://developer.apple.com/documentation/avfaudio/avaudiosession/setactive%28_%3Aoptions%3A%29). Ignoring the error cannot protect the new microphone.

The old generation-only retirement policy was extracted without changing its behavior, then tested against explicit session probes. Four cases produced **3 failed tests / 7 failed assertions**, including wrong-owner deactivation and restarting the book over newer Chat audio. The initial lease correction fixed those cases. Independent read-only review then identified a newer intent that had already released, and a preparation that lost ownership during authorization. The six-case receipt reproduced those two gaps with **2 failed tests / 4 failed assertions**.

The final policy uses weak current-lease ownership plus reader generation for both activation and retirement. A monotonic in-process intent revision survives release, so a newer completed/cancelled action still invalidates old auto-resume. The originating capture's own revision is passed back explicitly; an unstarted capture cannot reuse a previous recording's revision. Authorization and file-download awaits recheck ownership before changing the shared session. Voice-message playback takes focus from the previous reader. Audio revisions remain process-local and are excluded from voice receipts/cloud records.

This follow-up uses task-owned build outputs and a separate iPhone 17 Pro simulator (`Leafhour Voice Chat 20261108`, iOS 26.4). Existing simulators/data were retained. An earlier stalled local test-host attempt was interrupted and is not a regression result. The isolated RED receipts above ran actual production retirement/activation handlers against session probes; they do not establish real microphone recognition accuracy.

A post-commit live check also saved and re-read one **4,044-byte synthetic WAV** in the current designated test account. The original SHA-256 matched and anonymous access returned **401**. Its private runtime receipt remains local; no live model request was made. This later storage check is separate from the initial read-only checks above.

## Final follow-up receipts

- **490 native App tests: 488 passed, 2 skipped, 0 failed**, overall Passed (`native-release-final.xcresult`). This includes eight audio-ownership/intent regressions and two closed-bootstrap privacy checks. The same two explicitly selected sample requirements remain skipped.
- **157 source/release/vendor/voice contracts passed**, and the unsigned app/widget test build succeeded.
- Five non-island UI flows passed in `audio-ui-final.xcresult`; that bundle also had a failed center-coordinate island press and is not presented as an overall pass. Its tree showed both compact playing icons were present. The strengthened island test presses the actual visible leading image rather than the camera center. Compact/minimal content now reserves a bounded **28-point** region. Both explicit process-relaunch iterations passed in `island-visible-target-final.xcresult` (Xcode summarizes the unique case as one passed test). These receipts cover all six requested UI flows without concealing the earlier failed target.
- A combined candidate printed 488 native tests with zero assertion failures, then Xcode interrupted during a subsequent UI launch and could not finish its action log. It is not a successful overall receipt. A separate native rerun had one existing AX5 source-ink assertion failure; that unchanged case passed its isolated recheck, and the final complete 490-test run passed. No typography assertion or rendering implementation was weakened to obtain the final result.

The final screenshots were refreshed from the voice/history UI receipts and the visible-island-target repetitions. Runtime media and books are still synthetic; the real-device microphone, audible interruptions and physical camera cutout remain unverified.
