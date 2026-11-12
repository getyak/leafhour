# Implement unified reader and audio controls

Spec: `docs/design/2026-11-12-reader-controls/README.md`.
Approved November 12, with the additional explicit requirement that AI retains
the current sidebar chat and existing narrow drawer. Implement the real Web
reader, not the prototype's AI input placeholder.

## Binding constraints

- Preserve the existing chat trigger, sidebar/drawer ownership, drafts and history.
- One original audio media element and source/account owner. Expanding/collapsing
  is presentation only and never starts generation or resets playback.
- Silence on restore; accurate playback state; no invented duration or chapter
  percentage. Scope the seek timeline to the actual current clip.
- Keep uncertain requests fenced across all UI paths. Voice candidates are
  distinct from current output, and immediate replacement is explicit and bounded.
- Immersive listening retains reachable pause. Respect keyboard, reduced motion,
  text selection, source anchor and actual control clearance.
- Preserve paid-model, privacy, source, cancellation and publishing contracts.
- Audit all worktrees/branches; deliver this task while preserving unrelated work.
- Keep public build budgets and localization/copy provenance intact.

## Tasks

1. Audit preservation state and trace the current audio/dock contracts. Add
   meaningful failing regressions for restore/state/time, collapse versus stop,
   voice/unknown fences and shared controls. Implement the audio presentation
   and minimal command contract; verify affected audio suites.
2. Integrate the persistent unified dock, real lazy listening entry, settings
   presentation and immersive transport while reusing the current AI owner.
   Prove sidebar/drawer history and drafts survive audio/control actions.
3. Localize all new UI in the four catalogs, preserve historical copy evidence,
   run copy/build/runtime checks and rendered desktop/mobile/night scenarios.
4. Fresh whole-branch review; fix important findings with observed regressions.
   Consolidate commits, update existing PR #414 for its final implementation,
   merge under the authorized delivery rules, and synchronize local main.

## Integration review focus

Audio mounts after the dock or before it; scope disposal during lazy entry;
pending download/play commands versus real output; restored sessions without
metadata; voice change while preparation outcome is unknown; controller-owned
source jumps versus manual navigation; sidebar/drawer inert and keyboard focus;
native fullscreen completing after layout movement; reader startup boundaries.

## Verification

Use Node 22 and the repository's actual audio, reader, chat, locale and copy
fixtures. Run the complete deployment suite once final affected checks pass.
Rendered QA uses isolated data/public-domain text and synthetic audio, with no
paid model calls. Record local, hosted, published and device evidence separately.
