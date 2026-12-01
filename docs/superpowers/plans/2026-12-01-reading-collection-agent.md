# Reading Collection and Agent Implementation Plan

> **For agentic workers:** Use superpowers:executing-plans to complete the steps in order.

**Goal**  Save an exact reading selection on iPhone, find it on Web, revisit its source, attach personal or AI notes and continue reading with the Agent.

**Architecture**  Reuse account reading records, exact quote anchors and the notebook workspace. Keep user-authored text, AI explanations and model context distinct. Compose the DSH instructions from a shared reading policy and a versioned task selected by the host.

**Spec**  The approved Leafhour Agent and Muse design discussion on December 1, 2026.

## Global constraints

- Reuse existing account ownership, version checks, idempotency and deletion behavior.
- A plain save uses zero model calls. Selecting, opening and viewing a saved item use zero model calls.
- Resolve a saved selection through the authenticated reader records. Public URLs carry the record identifier, passage, version and layer without the selection text.
- The reader controls which private records enter an AI analysis. Ordinary Agent and existing MCP grants retain their current permissions.
- Preserve legacy records and present historical sources when current text can no longer be verified.

## Sequence

- [x] Verify notebook deep links and reader return with a source, translation and historical selection. Reuse the reader's exact highlight navigation.
- [x] Add iOS save actions and an owner-scoped, exact selection codec and client. Cover repeated saves, scalar-to-UTF-16 conversion, range mismatch and mixed selections. Verify the account projection on Web.
- [x] Make saved records and adopted AI results easy to rediscover and compare in the notebook. Preserve source lineage and use explicit selection, cancellation and adoption.
- [x] Introduce versioned instructions and matching tool capabilities for close reading, selected-text analysis, chapter recap, verified character evidence and notebook analysis. Keep default free chat and external grants separate.
- [ ] Run targeted host and native checks, complete independent review, then deliver through the repository PR gate.

## Review focus

Cross-account deep links, source version drift, translated text with an offset independent of original prose, repeated submissions after uncertain delivery, offline reading, and leaked private context through a broader task profile.

## Verification

- Local HTTP integration exercised the iOS write contract, account isolation, bookmark-free exact source links, plain saves without a model call, saved AI provenance, explicit comparison and a delayed save retry after an unsave.
- Changed Swift files passed the parser and all three native string tables passed property-list lint. Simulator execution requires the shared device session.
