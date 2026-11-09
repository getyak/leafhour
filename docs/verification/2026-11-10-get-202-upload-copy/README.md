# GET-202: upload and retry wording

Five visible catalogue keys now describe the next action and its timing in English, Simplified Chinese, Traditional Chinese and Japanese. This batch contains 20 individual agent review decisions and 17 changed values; it does not mark the full catalogue or any human reading review complete.

The chooser keeps the supported formats. The introduction describes when reading is available, and the explanation keeps confirmation before external text recognition and retention after upload. The receiving state says that the original is uploading. Retry wording covers both a retained-file upload retry and resuming an existing failed ingestion job. The controller, limits, consent and provider behavior are unchanged.

## Actual consumers and review

The upload modal uses `app/portal.js` and `app/home.html`; the retry and receiving labels also appear in `app/book-import-shelf.mjs` and `app/chat-book-upload.mjs`. The review inspected the controller's two retry branches, ingestion and upload state. It excludes hidden legacy upload labels that are not in this modal.

`copy-decisions.json` records before/after values, decisions and rationale for each locale. The ledger appends those 20 rows with exact value, consumer, source context and evidence hashes. Previous decisions remain in place, including 84 historical rows reopened by context drift. No human review is claimed. Independent language reviews accepted all 20 final entries; the final English and Japanese confirmation wording includes reviewer refinements.

## Verification

- The first related host run had 172 passes, one failure and 12 skips: the existing ledger integration test omitted this new evidence group from its total, and textlint was not configured for that run. After adding the new group's admission and controller-context assertions and configuring both pinned tools, the same 185 tests all passed, with no skips.
- Full catalogue lint passed with Vale 3.24.0 and textlint 15.8.0: zero new errors, 2,294 warnings and 357 existing debt alerts. No exception, debt or allowance was changed. `lint-summary.json` retains these distinct counts.
- Full site build passed. Native compilation was not run locally for catalogue, ledger, test and evidence changes; CI selects the applicable jobs.
- The exported inventory contains 2,516 catalogue keys: 22 agent reviewed and 2,494 still unreviewed. It also retains 7,327 unreviewed literal candidates, 140 protected literals and 4,398 dynamic expressions. This small batch does not approve those remaining items.

## Browser evidence

The actual reader server served the portal HTML, modules and styles on loopback with isolated data and all model/provider generators disabled. The browser intercepted every API call using a synthetic account and synthetic file; unknown and foreign requests were blocked. No real account, book upload or provider request was used. Offline capability was explicitly unavailable in this fixture and was not tested.

Both before and final after matrices passed 16 cases: four locales × widths 390/1440 × two interruption scenarios. With an existing failed job, retry invoked resume once without reuploading. With a simulated initial HTTP 503, retry uploaded the retained file again without resuming a nonexistent job. Both matrices checked the actual modal, receiving and retry labels, unchanged numeric file limits and absence of horizontal overflow. Each has zero page errors, foreign requests and unknown requests, and exactly eight expected console errors from the deliberately injected HTTP 503 responses. This is component and controller evidence in the actual portal, not production or real-account acceptance.

[Open the 24 side-by-side before/after pairs](comparison.html). The modal asks the reader to choose a supported book file; the receiving state communicates an upload in progress; the retry state offers one action that follows the actual retained-file or existing-job branch. Independent agent review checked natural phrasing and whether each line adds a concrete choice or consequence. The required two nontechnical readers have not evaluated these screens.

The 48 PNG files show before/after modal, receiving and retry states for all four locales and both widths; each visibly identifies the synthetic fixture. The reports include both retry scenarios. Screenshot coverage is not an independent accessibility audit, an offline acceptance test or evidence of successful recognition. The account-language warning visible in the synthetic shell is outside this batch's upload-copy acceptance.

An initial browser launch raced the browser startup, a scout needed its synthetic keepalive endpoint corrected, and an early baseline did not separately count expected HTTP failures. Those setup attempts remain in the private task artifacts. The complete strict baseline and final matrices recorded here were rerun after those corrections. An earlier after matrix preceded language reviewer refinements and is superseded by the final report here.

`source-hashes.json` binds the final catalogue and inspected behavior sources, ledger and integration test. Raw command logs, intermediate reports and isolated build output remain in the task's local artifact directory. No deployment or Apple release is claimed by this evidence.
