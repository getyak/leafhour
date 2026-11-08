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
- Final complete receipt: **481 checks, 479 passed, 2 skipped, 0 failures**: 480 App tests (478 passed, 2 skipped) plus the strengthened voice Chat UI flow. The skipped cases need a selected private large source and a separately prepared public-artwork fixture. This supersedes an earlier 477-test App pass and includes the final source-version, implicit-quotation and unread-answer regressions.
- The six-flow UI matrix passed all six UI cases: finite chat history/stable composer, slide cancellation, actual system island expansion, asynchronous Chat handoff, error recovery at accessibility size, and landscape release at accessibility size. That combined candidate bundle also contained a separate hosted-unit bootstrap failure and is **not** reported as a successful overall bundle. The final complete receipt above is overall Passed and repeats voice handoff with stronger on-screen geometry assertions.
- Native source/release/vendor and voice service contracts: **157 tests, 0 failures**. No hosted preview or new paid capacity was introduced.
- Authenticated read checks used only the designated test workspace, retrieving its credential from the macOS login Keychain in memory. Login/session matched the current Auth UUID; the canonical account-shelf route returned 200, and an absent random voice ID returned the expected voice-specific 404. No live book, note or voice was uploaded, and no live model request was sent.
- Baseline Apple receipt: **0.1.0 / 1.1.5**, exact source `3eb38d88`, upload COMPLETE / processing VALID, [Release iOS run](https://github.com/getyak/leafhour/actions/runs/42444609621). This is not proof of installation on the user's phone. The website's live release metadata remained `31535cb7` during inspection; native and web release states are separate.

An initial native test attempt failed to compile an async assertion; that assertion was corrected before recording the behavior RED result. One UI candidate briefly applied a View-only type modifier to `DynamicIsland`; it was moved into the expanded View before final compilation. The first six-flow UI candidate had five passes and the final-recognition tap failure. Another candidate passed the tap flow but lacked a stable live island after leaving the app: its setup had not required enabled playback or a playing receipt. The final test requires both before Home and captures expansion only after the actual system button is visible. These failed/candidate receipts remain separate from final evidence.

Cold hosted-unit attempts also tripped the existing isolated-app startup assertion before XCTest connected. Crash stacks identified `VideoAcceptanceFixture.makeModelIfRequested`, rather than a test assertion. The final invocation uses `build-for-testing` and a task-local copy of its generated `.xctestrun`, explicitly adding `--get317-acceptance` to the unit host's `CommandLineArguments` and resolving `__TESTROOT__`. No source isolation guard or repository scheme was weakened. This distinguishes an explicitly opted-in test host from relying on XCTest's runtime class-loading order. The failed bootstrap receipts remain retained.

## Native screenshots

These are runtime screenshots, with synthetic books and speech. The expanded island was captured after its system Stop button became visible and hittable. The small island image is a crop of the full screenshot, with no compositing. The voice screenshot shows the actual user-message text and audio above the later synthetic answer, with neither a reading guide nor an implicit quotation.

- [Expanded island crop](../../apps/ios/verification/2026-11-08-voice-chat-island/island-expanded.webp) / [full native frame](../../apps/ios/verification/2026-11-08-voice-chat-island/island-expanded-full.webp).
- [Voice as an ordinary Chat message](../../apps/ios/verification/2026-11-08-voice-chat-island/voice-chat.webp).
- [History at its real end with stable composer](../../apps/ios/verification/2026-11-08-voice-chat-island/chat-bottom.webp).
- [Source hashes and scoped receipts](../../apps/ios/verification/2026-11-08-voice-chat-island/evidence.json).

All local logs and xcresults are retained under `/tmp/leafhour-voice-chat-20261108`. Synthetic recognition uses an intentionally slow final-result fixture to verify the asynchronous handoff; it is not the real microphone or provider. Physical microphone recognition, device interruptions/tactile response and a physical camera-cutout check remain outside simulator acceptance.

## Delivery boundary

Source implementation, local verification, PR merge, exact-source CI, Apple processing, tester access and physical installation are distinct. Ordinary delivery follows the existing CI and TestFlight chain. Web publication is not manually bypassed, and this change does not add web microphone capture.
