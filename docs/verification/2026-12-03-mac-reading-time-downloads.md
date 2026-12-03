# macOS reading time and app downloads

December 3, 2026

- The Mac reader toolbar shows elapsed time from the shared foreground clock. Its popover pauses the clock and shows a date picker with device history and, for a cloud book, the account’s synced history. The two totals can overlap. The existing foreground clock and account ledger continue to own the recordings.
- The Mac and Web library footers link to the localized download section. The section links to the iPhone and iPad App Store listing and the native Mac build instructions. TestFlight retains its separate entry.
- Local checks passed for all 57 macOS package tests, the hosted Web build, and 64 focused Web tests. A signed debug build with temporary device storage showed the Chinese toolbar and time panel on the bundled public-domain Alice edition. Its 28-second device total matched the local ledger. The clock regression test verified steady reading, a pause when the window loses focus, and resumption when focus returns.
- Playwright in installed Chrome opened the downloads section from the expanded and collapsed sidebar at 1280 × 800 and from the mobile navigation at 390 × 730. It checked the localized titles and both destinations and observed no page errors or console warnings. Both external destinations returned HTTP 200. The live signed-in account history and a distributed native installer were outside these checks.
