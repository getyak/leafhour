# Persistent listening player verification

Scope: application-owned audiobook playback, direct listening-to-shelf return, a full/collapsible root player and silent relaunch recovery. Baseline: public `getyak/leafhour` main `c592c3a9ec57d98f829790c1cf0a0eed451a30f2`.

## Implementation

- `ListeningPlayback` keeps the active `ReaderSpeech` and canonical `ReaderSession` alive after reader dismissal. Opening another book does not adopt audio until playback starts.
- `LibraryModel` retains sync ownership for both a visible reader and a hidden listening session. Reopening the playing book reuses its canonical writer. Cached shelf display precedes asynchronous listening restoration.
- Profile-scoped `listening-session.json` contains book/source identity, selected voice and stable playback speed. Precise text/layer/fingerprint checkpoints stay in `ReaderState`. Ordinary receipt writes use the bounded cached index; actual source opening still verifies bytes.
- The root UIKit container reserves measured player height above tabs and above the keyboard. The default full bar can become a capsule; keyboard presentation automatically uses the compact shape.
- Returning from listening preserves output and selects the shelf. Explicit “继续读” pauses and returns to reading. Explicit ending clears only the restoration entry and retains the book's listening position.
- Playback guards reject a failed source even after the reader is gone. Reset invalidates callbacks from the old account. Removed books cannot restore into the root player.

## Review

An independent read-only agent reviewed the implementation. Four findings were addressed: repeated adoption/full-package hashing per passage; hidden-reader integrity failure not stopping audio; original/translation resume coupled to reading preferences; and full verification delaying first shelf display. Focused regression tests cover repeated adoption, bounded receipt persistence, hidden failure and independent listening-layer projection/resume. No independent physical-device acceptance is implied.

## Local evidence

| Check | Result |
|---|---|
| Scoped persistence, invalid identity/speed, archived book and bounded-save tests | 3 passed |
| Playback lifetime, replacement, silent restore, stop suppression, obsolete account callback, hidden failure, layer restore; root layout; Now Playing/system controls; existing opening behavior; cross-language voice restore | 23 passed across the focused native drivers (22 existing + 1 new voice regression) |
| Native interaction/vendor/reading-copy and semantic release/Apple-baseline/package host contracts | 97 passed, 0 failed, 0 skipped |
| Product copy export | Passed; no tracked inventory changes |
| End-to-end native synthetic UI | Passed in 159.190s: live shelf return, capsule, tabs, expand without restarting, silent relaunch, explicit end and suppression across relaunch |
| Keyboard coverage | Attached-window native geometry explicitly injected keyboard occlusion and passed; the UI screenshot used the Simulator hardware-keyboard mode and proves composer clearance, not a visible software keyboard |
| Real-account continuity, physical audible output and device lock-screen behavior | Not claimed by synthetic tests |
| Current PR CI, merge, Apple processing and TestFlight availability | Pending delivery |

The duplicate-adoption regression first failed with intent revision `11` instead of `1`. The bounded-save regression first failed because saving a small resume receipt read corrupted source bytes; the corrected implementation saves metadata while source opening still rejects the damaged original. The first listening-layer test accidentally had no matching target-language translation and passed before the fix; it was corrected to use an actual matching synthetic translation and now also checks the restored transcript projection.

Native builds share the workstation's existing simulator lock. Tests use a dedicated accepted DEBUG bundle identity and invented GET317 material, separate from account-owned books. Resource pressure was diagnosed without terminating other services or deleting another task's artifacts. Simulator, source/CI, released binary and physical-device results are distinct.

The two existing listening-to-reading UI regressions now use the explicit `reader-listening-read` action. Reading-time continuity and rotation/speed/pause behavior both passed (2 cases, 168.063s). The shelf-return action is independently covered by the global-player flow.

## Screenshots

Invented GET317 books only: [full shelf player](screenshots/shelf-full-player.png), [chat capsule](screenshots/chat-capsule.png), [silent relaunch](screenshots/silent-relaunch.png), [focused composer with hardware keyboard](screenshots/keyboard-clearance.png).

The first full UI run failed because a container accessibility identifier overrode its child button identifiers. The screenshot already showed the live player; adding an explicit accessibility containment group preserved independently reachable controls. The corrected isolated UI driver completed with `TEST EXECUTE SUCCEEDED`. A separate hosted-unit driver stalled before starting any cases and was stopped; the final UI run reused its completed build and did not rerun unrelated tests.

## Tracking and release

Linear read/create tools were unavailable. The existing authorized browser session and Linear's documented prefilled creation URL were used to create [GET-481](https://linear.app/getyak/issue/GET-481/keep-audiobooks-playing-from-the-shelf-with-a-persistent-mini-player), and its real title/project were read back before linking the delivery. The source declares minor version `0.5.0` from Apple-confirmed `0.4.0 (137)`; the existing workflow independently allocates the next build number. See [release notes](../../releases/ios/0.5.0.md).

## Final integration regressions

After merging the latest main (`7489bdbf`, narration language fixes), independent review also checked returning through a pushed book detail, ending from the full player, and resuming an original-language voice after reading another translation. Returning now clears only the detail navigation path and its swipe-depth flag; shelf query, arrangement and scroll state remain owned by the existing shelf. Both full-player End Listening actions use the same app-owned ending operation as the mini player, including a silent restored session that has not started output.

The cross-language regression first loaded the real synthetic voice capabilities successfully, then failed with the previous “confirm natural narration online” message despite a valid Chinese voice. Playback now validates against the recovered content language. Silent resume also derives voice lists and settings reconciliation from a source-version, passage, layer, fingerprint and offset-validated checkpoint. All network transport in that regression is a local URLProtocol fixture.

The initial detail-route UI attempt failed before entering the reader. Temporary fixture-only traces proved that the row-center tap did not invoke the detail button action; the button now defines its entire visible row as its hit region. Those temporary traces were removed before final acceptance. Dependency reuse was refreshed after another completed task removed its own module directory; no lockfile or fetch policy was changed.

The final detail-route UI flow passed in **181.664s**, including center-tap opening, complete navigation-stack return, a horizontal tab swipe after return, live collapse/expand, silent cold restore, and ending the silent session from the full-player menu followed by another cold launch with no entry. The same driver passed 22 existing native cases; the new voice test passed its playback/voice assertions but initially expected `zh` exactly while the local recognizer returned `zh-Hans`. Its assertion now accepts the Chinese language family; the focused rerun is recorded separately. This driver is not reported as entirely green because of that initial assertion failure. The earlier 159.190s flow and two existing reader regressions remain separate passing evidence.

The corrected voice regression passed in **1.078s** with `TEST EXECUTE SUCCEEDED`, using the previously compiled test bundle. A preceding build-and-test driver never injected XCTest into its idle app host; its process samples were preserved and only that task-owned driver was stopped. The replay is an infrastructure retry, not a second product fix. The final verification set is 3 core persistence tests, 23 focused native unit cases, 97 host checks, the 181.664s complete detail-route UI flow, and the two existing reader/listening UI regressions.

## Concurrent main version update

Candidate `664663b4` passed every selected CI job, including the CI gate and 18 native share-card cases. The pre-merge head/base check then detected main had advanced to `609fa795` (PR #390), a `0.4.1` narration patch release. Its three version-only conflicts were resolved while preserving the tested `0.5.0` app/project configuration; the predecessor is now `0.4.1`. No app Swift or test source changed. The patch's Apple receipt must be verified before this dependent candidate is merged/published; its source declaration is not treated as a released version. Current-head CI is rerun after this integration.
