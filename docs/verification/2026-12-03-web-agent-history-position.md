# Keep the visible Web conversation turn during a history refresh

When the Web Agent refreshes while the reader is browsing older messages, it keeps the first visible turn at the same offset. The latest-message control still moves to the end.

In compiled Chromium, a pending reply from another device completed while the reader was partway through an older answer. The refresh inserted another saved turn above it. The earlier build moved the answer down roughly 472 pixels. With the change, the same turn stayed within one pixel at viewport widths of 390 and 1180 pixels. The latest-message control reached the end, and the fixture made two history reads and zero generation submissions.

The local production build and 196 focused conversation tests passed.
