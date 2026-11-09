# GET-356 · Current reading continuity checks

[Issue](https://linear.app/getyak/issue/GET-356/make-ios-reading-resume-quietly-and-page-turns-feel-smooth) · November 10, 2026 · shared Apple M4 host

## Change

Three existing UI checks had retained assertions from the November 1 reader. The current progress caption is a percentage; navigation offers horizontal or vertical pages; tap and swipe now share one input behavior. Cold launch presents the cached shelf until the reader explicitly chooses Continue reading. These are existing product changes, not new behavior introduced by this patch. Shelf-first startup is recorded in [`d7a306ef`](https://github.com/getyak/leafhour/commit/d7a306ef19eafa4ff814b81adb66de19db061b0a); the unified-input decision is recorded in GET-417 and `cf218fc7`.

The updated checks verify actual source ink and current controls:

- 100: default horizontal pages, exact reverse-page recovery, the saved direction in another book, and persistence after relaunch.
- 101: automatic turning changes the actual source ink and progress; pausing and returning from the background keep it paused. A failed screenshot read cannot satisfy the page-change assertion.
- 104: instant presentation persists; a right-side tap reaches a different source screen; a left-side tap restores the original screen; a swipe reaches the exact same next screen. After cold launch, the reader must be absent and the exact book's Continue reading button must be present. Choosing it must restore the saved source screen without a position-conflict prompt.

Checks 100 and 104 compare exact settled body bands with chrome asleep. Check 101 separately observes screen-body movement and a later progress caption. No pixel tolerance was widened and no screenshot failure is accepted as a page turn. The book content is the existing synthetic GET-317 fixture, not an account-owned upload.

## Local evidence

| Source | Device and checks | Actual result |
| --- | --- | --- |
| `399294dc` | iPad, original 100/101/104 | 0 passed / 3 failed: obsolete caption, hidden caption, removed input picker |
| `dbd8fe2f` | iPad, updated 100/101/104 | 1 passed / 2 failed: first and reverse screenshots sampled different chrome geometry; 101 still preceded the screenshot-read guard fix |
| `23b8c4f9` | iPad, settled geometry and screenshot guard, 100/101/104 | 2 passed / 1 failed: 100 passed in 92.476 s; 101 in 40.801 s; 104 passed its input comparisons but still expected automatic reader presentation after cold launch |
| `98b3ee68` | iPad, only changed check 104 | 1 passed / 0 failed, 70.528 s: exact shelf continuation and saved-page recovery |
| `98b3ee68` | Primary iPhone, final 100/101/104 | 3 passed / 0 failed, first run on this source: 103.335 s / 36.048 s / 63.656 s |

Checks 100 and 101 are unchanged between `23b8c4f9` and `98b3ee68`. Their passing iPad evidence and the targeted 104 rerun are separate runs, not a newly executed three-test suite. The final three-case iPhone run uses the unchanged `98b3ee68` native source, SHA-256 `166de75f09360dd7231d5f5c43fa5aa950a3955b58fc9e63eea36ad5a85346e9`.

The original iPad gap was a borrowed-device conflict. This follow-up uses the existing iPad session pool and shuts down only the device it borrowed. It does not recreate, erase or shut down another task's simulator. Tests run through `dev-ios-session run`, with the scoped synthetic bundle `org.leafhour.get317.testing`, the normal `Leafhour` scheme, and no GET-328 acceptance opt-in. GET-328's consumed seven-case acceptance run was not repeated.

Independent review found and fixed the nil-screenshot false-positive path in 101. The settled-geometry and explicit-continuation deltas then had no remaining P0/P1/P2 findings. Runtime results are reported separately above. Initial failures remain in the retained evidence; they are not classified as flaky.

Logs, source hashes, commands, exits and raw xcresults are retained in host task artifact `ai-test-GET-356-ipad-matrix.7Cp0IF`. The artifact contains synthetic screenshots only and is not committed as application data. This patch changes UI tests and verification documentation, not the shipped binary; the existing iOS release classifier treats both paths as non-binary.

## Remaining acceptance

The [original November 1 report](../2026-11-01-get-356/README.md), including the 50-turn Simulator benchmark, remains historical evidence. This follow-up neither replaces the original physical iPhone/iPad requirements nor establishes display-frame performance, VoiceOver acceptance, two-device progress reconciliation, or TestFlight update continuity. GET-356 remains open until its remaining original requirements are actually verified. CI and merged-source evidence are added to the linked PR and issue after delivery.
