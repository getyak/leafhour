# Mac sidebars, reading time, and devices

On December 4, 2026, the signed local Mac app opened the bundled edition of *Walden* in Simplified Chinese with an isolated library. The toolbar showed a static clock while the reader accrued time. Clicking the clock showed the session duration. Opening Contents dismissed the timer. At 760 points wide, the contents retained the current chapter and readable wrapped titles, and the right sidebar switched from Notes to AI. The Devices page opened from the shelf and displayed the signed-out Mac's local reading total.

The device view uses the same account reading summary and platform projections as Web and iOS. Its This Mac view includes local intervals and pending uploads. All Devices uses the server's union of confirmed intervals. The explicit sync action retries account-bound Mac snapshots and then reads the summary again. The shared core now validates a chapter-first package against its stable cloud edition identity when loading and saving time.

- The final Mac suite ran 83 tests, with 81 passing and 2 opt-in audio tests skipped. The shared native core suite ran 558 tests, with 556 passing and 2 skipped.
- The isolated native integration used a chapter-first package. A failed upload retained the session and its local duration. A retry sent the same session ID, and the matching receipt cleared the pending entry. The account view then reflected the synced time under macOS and All Devices. Signing out switched to the separate device scope.
- The server's reading-summary and cross-device HTTP suites passed all 7 tests. They cover interval overlap, prior records, platform attribution and account isolation.
- The production test account returned a validated December 2026 summary with Web, iOS and macOS projections in the Singapore time zone. This check read existing data. Upload and retry were verified against isolated fixtures.
- Both Mac localization tables passed plist validation. The repository copy lint passed without new blocking errors.
