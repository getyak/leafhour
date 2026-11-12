# Unified reader and listening controls

Implemented from the [approved design](../../design/2026-11-12-reader-controls/README.md)
on top of `843dacdd2b80ad50b6e6e761cc6bf04a91ba6e7a`.

The real AI conversation keeps its original desktop sidebar, narrow drawer,
automatic expansion preference, history and drafts. Its original trigger moves
into the shared dock; this implementation does not use the prototype AI input.

The listening entry loads the existing audio owner through its existing lazy
entry. The same media element and source/account scope survive collapse,
source return, sidebar changes and immersion. Compact restore stays silent and
does not display an unknown duration or a growing queue fraction. Expanded time
is the current media clip's actual clock. Source text remains selectable.

End listening saves a loaded clip's actual position and preserves the verified
saved position when no media has loaded. Voice preferences affect the next
explicit start; an ongoing continuous session retains its engine and voice.
Changing voice from the current passage is explicit, starts at its source anchor,
and retains the previous voice identity until new output starts. Audition is
hidden while a book or dialogue session is retained.

Uncertain audio remains a distinct owner state after closing the controls.
Preparation and transport commands share its fence. Checking it uses its
original session/job or idempotency key; it cannot authorize a fresh synthesis.
Cached current output remains usable after a later preparation failure. The
same pause action remains reachable in immersion and inside the mobile AI
drawer, including its background-inert state.

## Evidence

- The initial four behavioral regressions were observed failing before the
  implementation. Fresh final review found five important issues; each received
  a fix and regression coverage: silent restore position, continuous voice
  identity, uncertain outcomes, stable selectable quote nodes and browser play
  rejection. Historical fixture assertions were updated only where the approved
  behavior changed; media pagehide fixtures now represent loaded media explicitly.
- 646 affected audio/reader/chat/locale checks passed, and all 12 typography
  checks passed. No text was reduced below the existing 12px functional floor.
- Real Chromium at 1440×900 and 390×844 passed silent restore, shared surface,
  actual media state, source return without stopping output, selectable quote,
  draft preservation and reachable immersive pause. The narrow drawer pause
  action was checked inside the drawer rather than in its inert background.
  See [browser report](browser-report.json), [expanded mobile](mobile-expanded.png)
  and [night mobile](mobile-night.png).
- Copy export and pinned Vale 3.24.0/textlint 15.8.0 passed with zero new T1
  errors and zero stale bindings. Existing warnings and 352 documented debt
  entries remain visible. Historical copy source context is frozen separately;
  this implementation does not invent renewed human approvals.

`npm run verify:deploy` completed successfully: 5,884 tests, 5,881 passed,
three skipped, zero failed or cancelled. The isolated reading runtime built and
initialized 934 files (9.1 MB) without model requests. The public build checked
804 files and 20 registered media assets; the release allowlist checked 1,708
software files. Reader startup remains within its unchanged 320 KiB JavaScript
and 200 KiB CSS limits.

After the final pending-media/quiet-display adjustments, 168 audio/dock/locale
follow-up checks passed. The final context/dock/typography run passed 59 checks
with one tooling-dependent skip. Local execution, hosted CI, merge, production
deployment and physical device acceptance remain separate facts.

## Limits

Browser evidence uses isolated local accounts, public-domain Alice and a silent
synthetic WAV. It proves actual media lifecycle and UI behavior, not voice
quality, word alignment or provider synthesis. No paid provider task was issued.
Safari, a physical iPhone keyboard and physical system media controls were not
tested in this run. Web audio still belongs to the current reader document.
No iOS version or production deployment is part of this change.

## Preservation

The local audit covered 29 worktrees and 200 local branches, including four
dirty worktrees. Unrelated tracked work, untracked outputs and old recovery
history were left intact. The delivery contains this reader control task only.
