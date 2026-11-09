# GET-460 — cover-led library verification

Scope: https://linear.app/getyak/issue/GET-460

The default grid shows covers, titles and authors. Long press and selection retain book actions; a leaf on the cover identifies actual finished status. Favorites reuses the existing account-scoped pin collection. Continue Reading skips finished books without changing recent-book/autoreopen history, and its chapter label is bound to the same account/book. Native pages draw behind transparent tab appearance while safe areas reserve the measured bar height and keyboard ownership remains in the root.

## Local results

- Xcode 26.6 / iOS 26.5, Primary iPhone, isolated `org.leafhour.get317.testing` bundle.
- 50 app tests passed: 24 LibraryActivity, 23 LibraryPresentation, 3 RootTabLayout (portrait/landscape safe area and keyboard contraction/restoration).
- Cover grid → long press → favorite → Favorites filter → open reader: passed after supplying the fixture with the complete synthetic account shelf and revision-checked pin endpoint.
- Horizontal root paging and global chat keyboard/composer: 2 UI tests passed on the same production geometry before the chapter-label correction; they were not rerun after that unrelated correction.
- Copy export and `git diff --check`: passed.
- Independent review: one P2 (chapter from the recently finished book appearing on a different Continue Reading card) fixed and re-reviewed; no remaining confirmed P0/P1/P2.

## Earlier failures retained

The initial regression compiled RED before Favorites existed. Two initial assertions incorrectly expected UIColor.clear rather than UIKit's normalized nil selection indicator; corrected to test transparent semantics. A later UI run could not favorite because the existing synthetic transport exposed only a legacy read-only shelf. Added the real account-shelf protocol to the opt-in fixture, then the complete favorite/filter/open path passed. Retrying alone was not treated as a fix.

## Evidence and limits

[Grid](cover-grid.png), [Favorites](favorites.png). These screenshots contain invented fixture books, not account-owned reading records. They were visually inspected: finished leaf, absence of permanent ellipses/status text, and book content visible behind the native glass bar. Logs and xcresult attachments are retained under `/Users/cubxxw/.local/share/leafhour-reading-evidence/get-460-20261109/`.

These are Simulator results. Physical-device, TestFlight and production acceptance are not claimed; remote CI and merge are recorded separately in the PR.
