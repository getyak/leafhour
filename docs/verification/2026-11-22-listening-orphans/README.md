# Listening Live Activity orphan cleanup

The reported symptom is an island remaining after the app is swiped away.
Apple explicitly documents that Live Activity lifetimes are independent of the
host process and activities remain after force quit:
https://developer.apple.com/news/?id=qpqf1gru

The app currently requests local activities with no push token. No termination
callback can guarantee an asynchronous Activity.end after force quit. A
staleDate would mark content stale, not dismiss the activity. This change does
not claim immediate removal at force quit.

## Change

Previously the publisher only enumerated old activities when another listening
session published content. Reopening to the library left orphans untouched.
On initial scene activation and later returns to the foreground, the app now
reconciles activities against the publisher's desired session. With no live
session all previous activities end using the existing immediate dismissal
policy. With a live session its card remains. Cleanup uses the same serial
queue as publication and stop, including their existing owner checks.

No playback is started by reconciliation. Paused/background listening behavior
and the existing stop intent's orphan-token cleanup remain unchanged.

## Verification

- `node tools/verify-ios-vendor.mjs`: passed.
- `git diff --check`: passed.
- `node --test tests/ios-*.test.mjs`: 345 tests, 342 passed, 2 skipped,
  1 failed: `ios-private-delivery.test.mjs` / “signed IPA stays on one
  ephemeral runner and is never uploaded to GitHub artifacts or releases”.
  The workflow-parser dependency Ruby is absent (`spawnSync ruby ENOENT`).
  This contract suite does not execute the changed Swift lifecycle logic.
- XCTest cases added for idle orphan removal, active-owner preservation and
  forwarding through the media center. They have **not run** here: this Linux
  workspace has neither Swift nor Xcode (`xcodebuild -version` exits 127).
- Native build, simulator tests and physical-device acceptance remain pending.
  No TestFlight upload or release-version change was performed.

## Required native acceptance

1. Run ReaderListeningActivityTests and ListeningSystemControlsTests, including
   the existing suspended creation, replacement, dismissal and stop tests.
2. On an iPhone with Dynamic Island, start listening, background and force quit.
   Reopen to the library without starting listening: the old activity should end.
3. While playing and while paused, background normally and return: the current
   activity should remain, with no duplicate card and no interruption.
4. Force quit again; try the existing “结束听书” action on the orphan. Confirm
   token-specific cleanup works without restoring playback. Immediate cleanup
   on force quit itself remains a platform limitation of this local design.
