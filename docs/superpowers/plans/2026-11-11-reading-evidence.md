# Reading evidence implementation plan

**Goal:** Show concrete, truthful lookup receipts and directly reachable passage
citations in the existing quiet reading conversation.

**Architecture:** Derive bounded metadata at the reading-tool boundary, preserve
it through the chat service, and render it lazily with answer evidence. Reuse
the reader route's version/layer validation and existing navigation ownership.

**Spec:** `docs/superpowers/specs/2026-11-11-reading-evidence-design.md`

**Constraints:** No new dependencies, paid requests or native release. Preserve
other work and follow the normal PR/CI/merge flow. Publication uses only the
existing hourly publisher. Tests use isolated fixtures.

**Review focus:** Concurrent same-tool calls must not swap receipts; failed or
cancelled operations cannot look completed; unavailable books cannot leak
metadata; partial results cannot imply complete chapters; locale changes and
source navigation must retain drafts and source identity.

## Implementation

- [x] Add failing tool/service tests for receipt targets, results, sanitization,
  empty/partial outcomes and concurrent call IDs.
- [x] Add a focused server receipt module and preserve its allowlisted fields in
  `server/reading-agent-tools.mjs` and `server/reader-chat.mjs`.
- [x] Add failing DOM/navigation tests for direct source disclosure, detailed
  receipts, legacy compatibility, locale retention and version/layer links.
- [x] Implement lazy evidence rendering, quiet CSS and all four UI catalogues.
- [x] Exercise the real reader with an isolated local generator in desktop,
  mobile and night appearance; inspect source return, errors and overflow.
- [ ] Run affected checks and the required Web build/copy checks, review the
  branch, then submit one PR and follow CI through normal merge.

The approved study and follow-up settle the design direction; execution is
continuous in this chat. A fresh reviewer checks the completed branch.
