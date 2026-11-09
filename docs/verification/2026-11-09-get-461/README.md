# GET-461 — latest marginal exchange

Scope: https://linear.app/getyak/issue/GET-461

Book conversations now place the latest question with its answer when opened/reopened. Existing history takes precedence over the reading guide; empty conversations retain guide entry, and explicitly selected saved answers retain their exact target. New running exchanges are anchored at the question before the first answer delta. Delayed initial placement checks user-browsing intent, current turn and explicit-target priority before and after yielding.

Only marginal notes use compact question/answer blocks, actual reading serif type (including bundled Noto Serif SC Chinese glyphs) and smaller paragraph spacing. Three follow-ups share one compact row with complete accessibility labels and 44pt targets; accessibility text sizes use the full vertical arrangement. Message roles, quoted authors, source text, copy/share and history data stay intact; visible role headings give way to the block hierarchy.

## Current local validation

- Xcode 26.6 / iOS 26.5, Primary iPhone, isolated `org.leafhour.get317.testing`.
- 29 ChatMarkdown app tests passed, including actual CoreText Chinese font runs, Dynamic Type, style-cache invalidation, original text/Markdown/table/code, finite scroll boundaries and browsing intent.
- 2 final UI tests passed: open/reopen latest pair then directly send a follow-up; open an explicitly selected older quick answer and clear its unread state only after actual display.
- The separate history-browsing/composer boundary UI passed on the reviewed scrolling logic before the final font/chip-only adjustments; not rerun after those presentation changes.
- Independent review confirmed all reported P1/P2 fixes and found no remaining confirmed issue. Copy export and git diff whitespace checks passed.

## Earlier failures and fixes

The renderer regression first compiled RED before marginal typography existed. The first latest-pair UI failed because the local fixture history was overwritten by its empty remote chat receipt; the opt-in transport now returns matching history. Review found delayed-load and new-running-turn scroll races, plus stale placement after Task.yield; each was corrected. Screenshot inspection showed Latin serif alone still used sans-serif Chinese, so the renderer now uses the reader's explicit CJK cascade. Its first compile exposed MainActor isolation and a role-label scope typo; both were fixed before the final passing run. A misspelled selected quick-target test name in an earlier command was not counted; the exact test above passed separately.

## Evidence and limits

[Latest pair](latest-pair.png), [New exchange](new-exchange.png). Screenshots show invented fixture text and no model requests. Native results and attachments: `/Users/cubxxw/.local/share/leafhour-reading-evidence/get-461-20261109/`.

A delayed reading-guide expansion with existing history has not been separately exercised. These results do not establish TestFlight, production or physical-device acceptance; CI and merge are tracked in the PR.
