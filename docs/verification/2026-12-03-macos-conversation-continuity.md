# macOS conversation continuity

Refreshing a book conversation merges account turns and local-engine turns by their saved timestamps. Existing undated entries stay readable before the dated conversation. A verified server turn replaces the cached copy with the same ID. The unsent draft stays with the book.

- The isolated account test loaded interleaved Mac and account turns, a duplicate, an older edition and an unsent draft. It checked the order, the corrected saved answer and what a reopened conversation reads from disk.
- All 11 macOS package tests passed. No model or production account was used.
