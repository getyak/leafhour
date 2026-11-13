# GET-520: interactive native page turning

Scope: [GET-520](https://linear.app/getyak/issue/GET-520), based on `main 1fbb14ca`.

## Behavior

Horizontal drags now preview the real adjacent text/PDF page continuously. The
page holds its position when the finger stops. Release distance and velocity
decide whether to finish or return; a reversal, cancelled recognizer or changed
reading context cannot commit the old gesture. Only a committed turn uses the
existing source-anchor and translated-viewport persistence paths.

The mounted reader never navigates to manufacture a preview. Same-window text
uses a separate TextKit view. Chapter/window boundaries use a read-only local
session, the existing bounded text window and the same anchor-restoration
geometry as the real destination. Revealed originals, translation markers,
font and Dynamic Type are retained. PDF previews use the actual adjacent page.
The two temporary pages continue moving together on release, avoiding a second
transition or a jump in the visible destination strip.

Direct manipulation slides the two temporary pages; tap-triggered native curl
is retained. `none` and Reduce Motion use nonanimated navigation. Selection,
links, vertical reading, PDF zoom, AI pull and bookmark gestures retain their
existing ownership. Navigation, source, viewport, presentation and preference
changes invalidate held input. No model generation is introduced.

## Local evidence

- Xcode 26.4, iOS Simulator 26.4, dedicated `iPhone 17 Pro Agent QA`.
- Full LeafhourCore suite: **515 tests, 2 skipped, 0 failures**. The skipped
  checks remain unverified; 513 tests executed successfully.
- Final native regression run: **89 tests, 0 failures**, including the
  visual-regression correction described below. The fixtures use
  isolated synthetic TXT/cloud-copy/PDF content. Earlier attempts exposed a
  fixture setup problem: unbound UIWindows cannot supply a real visible-window
  snapshot. The drag fixtures now require the foreground UIWindowScene.
- Full `npm test`: **5,884 tests, 5,862 passed, 4 failed, 2 cancelled, 16 skipped**.
  The four failures were `doubao-transcription` initialization-before-audio,
  two `get273-safari-parent-io` process-exit assertions, and `home-auto-entry`'s
  verified-account window. Two `reader-runtime` cases timed out.
- Isolated recheck of those first three files: **38 tests, 37 passed, 1 failed**.
  The remaining failure is
  `tests/doubao-transcription.test.mjs:71` (`packets` was 0 instead of 1 with a
  50 ms initialization timeout). No transcription/provider code changed here.
- Isolated `reader-runtime` recheck: **10 tests, 9 passed, 1 skipped, 0 failures**.
  These results do not turn the failed full-suite run into a green run.
- Copy export completed with no inventory changes. Copy lint passed with the
  checksum-pinned Vale 3.24.0 and textlint 15.8.0: no new T1 errors and no stale
  bindings; 352 documented debt alerts and 2,336 warnings remain visible.
- Independent review identified boundary transparency, bounded-window geometry,
  revealed-original state, release continuity and stale fallback contacts;
  each was addressed. The final review found no remaining confirmed important
  defect. Subsequent context validation also invalidates stationary held input
  when preferences change.

Visual inspection of the held-page attachment found that an offscreen
UITextView's scroll layer displaced same-window text to the bottom of the
preview. A new top-region ink assertion reproduced it (0 pixels, expected more
than 200). Preview rasterization now draws the same TextKit glyphs/backgrounds
at `textContainerInset - contentOffset`, including attachments and the reader's
existing line clipping. The final 89-test rerun passed, including the new ink
assertion; fresh held-page and adjacent-chapter screenshots were inspected.
Both temporary pages show real text at the same reading top. These are
synthetic component screenshots, not physical-device UI acceptance.

Local build/test logs and result bundles use `/private/tmp/leafhour-get520-*`.
They are machine-local evidence, not part of the runtime or a public release.

## Repository and delivery state

Fetched and pruned the current remote, inspected all 29 worktrees and local
branches, and checked the open remote PRs. The starting checkout was already
at remote main. Untracked local screenshots/recovery patches remain untouched.
Six uncommitted hourly-publisher files in the separate book-audio worktree were
preserved. Historical/superseded branches were not reintroduced.

The only pre-existing open PR is
[#415](https://github.com/getyak/leafhour/pull/415). Its initial independent
read-only review at `eac99fec` confirmed missing Ruby, a restrictive-umask fixture mismatch, two other
unresolved assertions, a timed-out web job and artifact-storage exhaustion.
The native job did not execute. Repository runner inventory currently contains
zero registered runners; recent main CI reports that Actions budget prevented
startup. During this task that separate branch advanced to `a92adc58`; its plan
and gate were still failing at the final audit, and registered runner inventory
was still empty. This task does not change runner provisioning, repository visibility,
permissions, tokens, billing, production routing or the publisher DB/witness.

This change's normal impact plan selects native and iOS release-contract jobs;
web and catalog jobs are deliberately unaffected. Current-commit CI, normal
merge and remote-main verification remain required. No failed check is bypassed.
The existing USD 0/month Actions constraint remains in force.

No new iOS archive, TestFlight upload, Apple build identity or physical-device
acceptance is claimed. The QA helper's initial open timed out during boot, then
reported the device busy with the build; live-account UI acceptance remains
unverified. Core, native fixtures, live login, CI, merge, release and physical
device acceptance are separate results.

## Direct publication requested on 2026-11-13

After the budget-blocked result was reported, the owner requested direct remote
publication and merge. This continuation uses actual local validation for this
delivery and keeps the failed/skipped GitHub results unchanged. Main advanced
through #415 and #417 to `b49f8a3f`; it was merged into the task branch without
conflicts. The affected hosted/classifier/policy recheck passed 104 tests, and
the 0.8.0 Simulator build passed. Native implementation files are unchanged
from the previously verified 89-test run.

Read-only Apple checks confirmed the exact Leafhour app and latest valid beta
0.7.2 (163). The matching receipt ZIP digest, source, successful release/CI runs
and live Apple build identity agree. The release declaration is 0.8.0/minor,
including the Xcode project, project generator and notes. Existing main/widget
profiles reference the exact configured certificate, whose private key already
exists in the managed Mac mini's signing keychain. No signing resource was
created and no private key was transferred.

Publication uses explicit local Xcode/altool commands, not forged
`GITHUB_ACTIONS` variables or the runner-only scripts. The actual main-triggered
Release iOS run must be terminal and skipped, with no archive/upload job having
executed, before its existing counter plus the audited offset is reserved for
the local build. An exclusive local lock and durable intent bind source,
version/build and verified IPA bytes. An uncertain upload is read-only
reconciliation, never another submission.

The resulting local receipt is independent evidence. It must not masquerade as
a schema-2 successful Actions receipt: the old automatic baseline reader cannot
consume it. A future return to that automatic path requires explicit baseline
reconciliation. Merge, archive, upload, Apple processing and beta observations
will be recorded separately in the PR and Linear delivery records. This native
release does not establish VPS activation or physical-device acceptance.

## Publication result

PR #416 merged as `5f541f7816fc617fe1acee7f3d7301ff1de5cb04`. The later main
commit `0c628dd1` changes only the separate VPS cutover documentation; native
inputs remain identical to the frozen archive source. Local main was updated
and unrelated worktrees, recovery material and untracked files were preserved.

| Evidence | Actual result |
| --- | --- |
| Release identity | Leafhour 0.8.0 (169), app `6828101923`, bundle `com.cubxxw.reader` |
| Build allocation | Release iOS run `43354563917`, counter 169 + offset 0; terminal/skipped, all jobs had no executed steps |
| Local source gate | 89 native tests; Core 515 total / 2 skipped / no failures; 345 final release-contract checks; 104 post-sync checks; 0.8.0 main/widget Simulator build; pinned copy lint passed |
| Archive/export | Passed using the existing exact main/widget profiles and distribution identity; exported IPA identity, icons, extension and deep signature verified |
| IPA SHA-256 | `0bdc884cbb55bf5d4f81d872a86d9e9f11fbdf0bb1f48e545ac6c524a454634b` |
| Transport | One altool submission; exit 0 at 2026-11-13 03:05:11 UTC |
| Exact Apple upload/build ID | `2a246897-a5e4-416d-b319-fa6924fbbb94` |
| Apple processing | COMPLETE / VALID, confirmed at approximately 2026-11-13 03:25 UTC |
| Beta observations | Internal `IN_BETA_TESTING`; external `READY_FOR_BETA_SUBMISSION` |
| Physical-device acceptance | Unverified; no installation or retained-data update is claimed |

The first signing attempt failed before an IPA or upload existed because the
existing signing keychain was absent from the user's search list. A controlled
signing probe reproduced the failure and passed when that same existing
keychain was temporarily included. The same frozen source/version/build was
then archived successfully. The original search list was restored. No private
key transfer, certificate/profile creation or ACL expansion occurred.

The private, independently verified receipt is retained on the managed Mac mini
and the operator Mac at
`~/.local/state/leafhour-release/2026-11-13-get520/confirmed-local-release-receipt.json`.
It records `evidenceType: local-macos-release`, the exact source/IPA identity,
local gate, skipped allocation run and Apple observations. Original failed,
skipped and intermediate processing records remain intact. No GitHub success
status or legacy schema-2 receipt was manufactured, and no additional upload,
external beta submission, tester invitation or audience change was performed.
