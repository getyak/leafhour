# macOS shelf scrolling during downloads

An AppKit window hosted the native **My Library** view on Apple silicon with macOS 26.3.1. An isolated account fixture supplied 360 books. Each run started two offline saves of 144 chapters and scrolled the native clip view through 28 increments in both grid and list layouts. The grid case cancelled a save while the list case waited for it to finish.

| Check | Before | After |
| --- | --- | --- |
| Grid tile height during a save | 251 → 281 pt | 251 → 251 pt |
| List row height during a save | 60 → 86–90 pt | 60 → 60 pt |
| Progress invalidates an unrelated book | Observed | Zero invalidations |
| Grid scroll-step p95, median of five runs | 87.3 ms | 40.6 ms |
| List scroll-step p95, median of five runs | 103.8 ms | 72.2 ms |

The scroll-step measurement includes the 8 ms suspension in the test driver and the time until the main actor resumes. List measurements varied across runs. Viewport stability and row height are the regression assertions.

The tests also checked cancellation, successful publication of the other offline copy, and retry after a server error. The full macOS suite passed 108 tests with two skipped, and the shared native core suite passed 557 tests with two skipped.

```sh
swift test --package-path apps/macos --filter DesktopShelfDownloadTests
```
