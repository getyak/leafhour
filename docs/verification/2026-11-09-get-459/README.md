# GET-459 — notes and bookmarks first

My Reading defaults to All. Seven-day time is one secondary row, with its chart expanded on demand. Notes and bookmarks have equal sections and separate All entries. All/Web/iOS filters apply to records and time together; returning from a bookmark uses the existing version-checked navigation.

The account and native views combine actual time intervals rather than adding overlapping totals. Notes use the same identity conversion as CloudBookSync, including non-UUID IDs and questions. Newer native edits keep their body, source version, original role and provenance. Anonymous/account changes clear the presentation context.

New records carry explicit web/iOS provenance through normal reading, offline outbox, portal, native JSON and native streaming chat. Notebook question mirrors and reading completion marks retain it. Old unclassified records stay in All. An ownership header is never treated as platform provenance. Existing focus/estimate/manual time meanings are unchanged. Native bookmarks remain separate from notes; this change does not invent web bookmarks or migrate private records.

## Verified locally on 2026-11-09

- 139 affected Node tests passed, 0 failed/skipped: reading clock/manual/outbox/marks, platform projection, Web transport, chat mirrors and record service.
- Core suite: 469 tests, 467 passed, 0 failed, 2 optional user-sample/directory tests skipped. Includes real sync-ID conversion, source versions, source/role attribution, overlapping intervals, explicit stream headers and incomplete interval rejection.
- Native App: 22 LibraryPresentation cases passed. Native UI: 7 Journal cases passed on the existing Primary iPhone, iOS 26.5, Xcode 26.6. Covers first-screen note content, All default, source filtering, bookmark return, chart/calendar, search, error state and accessibility text size.
- A final screenshot-only rerun of the default notebook case also passed. Screenshots use invented, clearly labeled fixtures; no real-account journal, private book or model request is represented as accepted.
- Independent review found and fixed incorrect owner-header inference, native stream and portal/outbox omissions, question mirror provenance, actual synced-note IDs/roles and completion-mark provenance. Final read-only review found no remaining confirmed P0/P1/P2.
- Earlier native compilation rejected access to an internal Boolean helper; replaced it with public enum comparison. The stream-header regression first failed with a missing header and passed after the real streaming request was fixed. These failures remain in the local evidence.
- A local dependency installation stalled on downloads and was cancelled. The affected tests above ran successfully; a complete dependency installation is not claimed.

[Default notebook](default-notebook.png) · [All bookmarks](bookmarks.png)

## Delivery and runtime boundaries

PR CI and merge are tracked independently. A read of `https://leafhour.com/release.json` during this work returned `sourceCommit=a1a51e02387073ef68e3a16b4746789cff0aad12`, so the new server projection was not yet live. Existing servers remain readable; absent platform/interval information stays unknown rather than being added or relabeled. Production deployment, real-account continuity, Apple/TestFlight and physical-device acceptance remain separate from these synthetic checks.

## CI follow-up

The first web CI job stopped at the deterministic copy-export guard: new client-platform fields changed literal candidate locations/counts. Regenerated the tracked inventory and candidate CSV with the repository exporter; no reviewed-copy, debt, allowance or product strings were changed. A second local export produced the same bytes. Full remote CI remains the merge gate.
