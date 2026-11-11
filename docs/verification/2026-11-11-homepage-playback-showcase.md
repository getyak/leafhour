# Homepage playback and synchronized product demo

The initial request held implementation locally. The user's subsequent
“更新到远程” authorizes commit, push and the repository's normal reviewed PR
delivery. No native app replacement or new narration generation is included.

## Behavior

- The existing paper stage, book typography and overlapping device composition
  remain. Original reading, bilingual comparison and Ask AI share one playback
  clock, one public passage and matching localized questions/replies in both
  device frames. All four homepage languages are supported.
- Ask AI opens a Web sidebar and a corresponding phone conversation. A dark
  question bubble, a soft response surface, progressive reply text, source link
  and composer replace the previous isolated example paragraph. Long phone
  replies scroll with their reveal so the final source link stays reachable.
- The demo pauses for hover/focus, manual selection, an explicit pause, hidden
  documents and offscreen content. Explicit play also works while the play
  button retains keyboard focus. Reduced motion uses manual controls with full
  replies. Timers are released on disposal; static reading modes do not poll.
- The existing Alice MP3 remains byte-for-byte identical. Metadata loading
  exposes its duration before playback. Eight phrase cues follow media time,
  including seeking backward and playback completion. Unspoken text reserves
  its space, avoiding card jumps. A full accessible transcript remains, and
  audio/metadata errors retain the original text.
- Cue boundaries are local whisper.cpp DTW estimates at phrase granularity,
  not verified word alignment. Their text reconstructs the original transcript.

## Native reference and data boundary

The dedicated iOS QA app on mac-mini was opened through `agent-qa open leafhour`.
Its fresh receipt confirmed both server identity and visible native account
identity for the authorized test account. The actual library, public Alice
reader and saved reading conversation were inspected to inform the layout.
Existing conversations were not modified and no new model request was sent.
The existing paused QA watcher was left paused.

The homepage phone is an animated HTML product demonstration, labeled as such;
it is not a screen recording, an authenticated live account mirror or a new
native app build. Public sample passages and authored example answers are the
only content rendered there. Native account screenshots and saved conversation
content remain outside the repository and are not homepage assets.

## Verification

- `node tools/build-vercel.mjs`: passed.
- Homepage tests plus the affected reader dock/chat/conversation/UI suites:
  258 tests passed, no failures.
- Headless Chrome on the real local service: shared carousel state, partial
  reply synchronization, explicit pause/resume while focused and full loop
  verified; all four languages checked at 1440, 768, 390 and 320 px, with the
  phone present and no horizontal document overflow.
- Actual MP3 metadata/playback, pause, backward seek, ending, full-transcript
  fallback and reduced-motion controls verified in Chrome. No page errors or
  private API requests occurred during the homepage checks.
- Offscreen playback stops without catch-up. The phone bilingual excerpt fits
  inside its frame at 390 px; the paper demo retains dark ink in night mode.
- `git diff --check`: passed. Public screenshots used for inspection are in
  `/tmp`, not the source repository.

Local preview: `http://127.0.0.1:8330/en` (also `/zh-hans`, `/zh-hant`, `/ja`).

## Remote-delivery integration

Integrated public main `3793ac18` before delivery. Independent read-only review
found no blocking runtime issue. Full regression exposed eight historical
copy-ledger tests that assumed old source context remained current. Those
historical chain proofs now use an explicit pinned pre-sidebar test fixture;
a separate actual-source regression preserves all 41 newly reopened locale
bindings and the original 60 unknown bindings. Production review records and
the ledger implementation are unchanged; this is not an automatic reapproval.

Final local delivery checks: 315 affected tests passed without failures or
skips, including the ledger, portal, typography and reader suites. The initial
full sweep ran 5,820 tests (5,807 passed, three skipped) and exposed ten stale
historical/portal/type assertions; these were corrected and rechecked in that
affected run. Runtime packaging, the Web build, public-build checks and release
policy checks passed separately. Pinned copy lint and canaries passed; the
homepage and 13 reader-settings browser checks passed with no page errors.
The final complete-tree CI gate remains the remote merge requirement.
