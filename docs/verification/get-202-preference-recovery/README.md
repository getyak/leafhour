# GET-202: reading-preference recovery wording

A conflict in reading preferences used “latest version,” which could suggest an app update. Four labels now name the preferences, keep the reader’s edited fields distinct from saved settings, and explain the explicit save required after reloading. The existing conflict, dirty-field merge, account boundaries and read-only recovery behavior are unchanged.

The sixteen locale decisions were independently reviewed by language and individually bound to the actual consumer and source hash. Eight obsolete Simplified/Traditional Chinese DevSpeak bindings were retired with their exact old contents in `retired-debt.json`. No new debt, exception or weakened rule was added.

| Verification | Result |
| --- | --- |
| Existing affected host and ledger checks | 82 passed, 0 failed, 0 skipped |
| Real pinned Vale 3.24.0 / textlint 15.8.0 | Passed: 0 new T1; 357 existing debt alerts; 2,294 warnings; 0 stale bindings / exceptions |
| Browser before and after | 8 cases each: en, zh-Hans, zh-Hant, ja at 390 and 1440px |
| Browser behavior | Conflict and failed reload retain edits; both reloads make no save; explicit retry makes exactly one save |
| Browser errors | 0 JavaScript exceptions or foreign requests; the final after matrix recorded one missing favicon HTTP 404; the initial baseline open also recorded that 404 and a sandbox warning |
| Independent final review | No confirmed P0/P1/P2 |

The standard frozen GET-201 settings fixture uses only synthetic in-memory identities and API faults. Its network and navigation fences remain enabled. Before source is `0ba2c882bf8b337679d9e2e9528263312ea144e4`; after source is `13f692d157f7c809f0db8f319916e0bc56445a75`. The final after matrix was repeated on the combined delivery source after merging the AI-app changes; its report replaces the earlier ead3f8d matrix, which remains in private artifacts. Reports retain the exact source and per-case API ledger. These are component and interface checks, not real-account conflict or Production acceptance.

Initial checks exposed an unavailable local toolchain, the expected old-copy assertions and a ledger count that needed the new admissions. The private toolchain was installed from the existing lockfiles; wording assertions were updated while preserving behavioral oracles. The initial pinned lint then identified exactly the eight old debt bindings. Failed logs remain in the registered task artifact. One fixture preparation was rejected before building because its source SHA argument was incorrect; the successful run used `git rev-parse HEAD` without changing the guard.

At this batch’s base there are 2,516 keys: 13 reviewed / 2,503 unreviewed. The sixteen decisions make that 17 reviewed / 2,499 unreviewed; 68 of 10,064 locale values are reviewed. Unknown literals and dynamic references are not approved by this batch. Human five-second tests, two nontechnical readers, the remaining catalogue/static review and full site/state comparisons are still outstanding. GET-202 remains in progress. Current-head CI, merge and any later Web publication must be recorded separately.

## Conflict, before and after

| Locale / width | Before | After |
| --- | --- | --- |
| en / 390 | ![Before](browser/before-en-390-conflict.png) | ![After](browser/after-en-390-conflict.png) |
| en / 1440 | ![Before](browser/before-en-1440-conflict.png) | ![After](browser/after-en-1440-conflict.png) |
| zh-Hans / 390 | ![Before](browser/before-zh-Hans-390-conflict.png) | ![After](browser/after-zh-Hans-390-conflict.png) |
| zh-Hans / 1440 | ![Before](browser/before-zh-Hans-1440-conflict.png) | ![After](browser/after-zh-Hans-1440-conflict.png) |
| zh-Hant / 390 | ![Before](browser/before-zh-Hant-390-conflict.png) | ![After](browser/after-zh-Hant-390-conflict.png) |
| zh-Hant / 1440 | ![Before](browser/before-zh-Hant-1440-conflict.png) | ![After](browser/after-zh-Hant-1440-conflict.png) |
| ja / 390 | ![Before](browser/before-ja-390-conflict.png) | ![After](browser/after-ja-390-conflict.png) |
| ja / 1440 | ![Before](browser/before-ja-1440-conflict.png) | ![After](browser/after-ja-1440-conflict.png) |

Reloaded-state screenshots and the full state messages are retained alongside these images in `browser/`. A timed five-second participant test has not run.
