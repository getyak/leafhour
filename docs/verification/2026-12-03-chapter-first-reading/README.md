# Chapter-first reading verification

Leafhour opens a native cloud book with its directory and the requested chapter. The first open uses the shelf checkpoint when present. On an older server, the existing manifest and chapter routes provide the same behavior. On reopen the native apps show the retained local page first. If another device has moved further, they fetch the newer position’s chapter without moving an active reader. Unavailable chapters offer retry without replacing the current page.

Each account and source edition has its own native chapter cache. Restoring or saving more chapters keeps the same edition identifier and reading records. macOS conversation drafts live outside the replaceable text package. Full offline saves run independently of opening a book and only publish after validation. Original uploads and the text reading copy are separate.

Web uses its full directory and loads the requested chapter without waiting for browser cache writes. Best-effort writes check the version of the retained cache before applying. An older opening cannot replace a newer pinned download.

## Local results

| Surface | Observed result |
| --- | --- |
| Shared native core | 549 tests executed, 2 skipped and no failures. Regression coverage includes adding chapters and whole-book saving with unchanged edition identity, notes, both translation variants and migrated Mac conversation data. |
| macOS | 30 tests passed. The first-open fixture failed with the previous route because it requested the whole archive. It passed with chapter-first opening. |
| iOS simulator | 50 focused application tests passed on iPhone 17 Pro Agent QA. The cloud fixture opened at the exact remote paragraph offset and loaded another chapter on demand. Three native UI tests passed for first opening, offline-save cancellation, and continuing to read another book while saving. |
| Web and API | 76 targeted cache, transport and chapter-store tests passed. A separate 30-test run passed HTTP, entry and offline build checks. The production web build succeeded. |
| Chromium | At 1280 × 800 and 390 × 800, the compiled reader displayed Alice’s first chapter from a single-chapter response. Selecting chapter 4 from the table of contents fetched and rendered it. Neither run raised a page exception. |

The native tests used synthetic accounts and content. The browser checks used an isolated loopback server and the public Alice edition. The results measure which content gates first paint. Real-account, production latency, physical-device and distribution checks are separate.
