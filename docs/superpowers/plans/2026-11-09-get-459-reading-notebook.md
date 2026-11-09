# GET-459 — My Reading as a notebook

**Goal:** Default to all records, make seven-day time secondary, and show notes and bookmarks as equal primary sections.
**Spec:** https://linear.app/getyak/issue/GET-459
**Architecture:** Combine account records and native saved records by stable book/note identity. Union actual time intervals, including local pending intervals. Track web/iOS provenance for new records; unclassified historical records remain in All. Native bookmarks remain separate from notes.

## Constraints and checks

- Preserve real records, drafts, source versions, account isolation and missing/partial states. Never infer a record's platform from its storage location.
- Add optional provenance and interval projections without changing existing time-source meanings or old snapshot identities.
- The All/Web/iOS selector applies to time, notes and bookmarks. Missing platform data never masquerades as zero or web data.
- Statistics collapse to one secondary row; notes and bookmarks each have an All entry.
- Verify interval overlap/deduplication, note identity and updated dates, bookmarks/source navigation, unknown legacy provenance, account changes and native UI.

## Work

- [x] Add source metadata/projection and actual interval coverage; test server projection and backward compatibility.
- [x] Add Core presentation helpers, note deduplication and provenance; test known/unknown sources and overlap.
- [x] Load account and local records together, including bookmarks, while preserving partial-state reporting.
- [x] Refine My Reading and cover first-screen notes, bookmark entry, compact source selector and expandable time in Simulator.
- [ ] Independent review, affected checks, PR/CI/normal merge, deployment and native acceptance recorded separately.
