# Web progress saves a source coordinate

The Web reader captures the line or page currently visible in verified original text when it flushes a progress checkpoint. It sends the Unicode scalar offset only when the records endpoint advertises support. The existing paragraph position accompanies the checkpoint for older clients and for reading modes in which the original position cannot be determined. A save receipt must echo an exact coordinate that was submitted.

Verified locally on 2026-12-03:

- 72 tests passed across pagination, reader entry, progress sync, save receipts, and offline position.
- The hosted build succeeded. In Chromium at 390 px, a trusted scroll in a synthetic private book saved source scalar 1331 and the local API returned 1331. The same character is at UTF-16 index 1350 and 9 px below the reading guide. No page errors occurred.
- In a separate browser session, a records response without the capability produced a successful save with the legacy paragraph ratio and no source coordinate.

The combined candidate exposed the reader JavaScript size limit. The progress transport now uses its existing public module URL and is preloaded with the reader. Reader build coverage verifies the shared URL, preload, and unchanged startup budget.
