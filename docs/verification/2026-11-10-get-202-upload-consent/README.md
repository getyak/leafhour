# GET-202 · Recognition information before confirmation

[Issue](https://linear.app/getyak/issue/GET-202) · November 10, 2026

## Change

The chat and shelf import cards offered an explicit PaddleOCR confirmation, but omitted the information shown by the older PDF onboarding UI. Both cards now show the actual recognition/total page counts, the limited page scope and exclusion of notes/conversations, and quota/pause/original-retention behavior before the choice. A keyboard-accessible privacy disclosure contains the existing warning that the provider's retention/deletion periods are unconfirmed.

This patch reuses the existing four-locale `pdf.consent.pages`, `pdf.consent.usage`, `pdf.privacy.title` and `pdf.privacy.help` values. It does not change or approve catalogue wording, the catalogue ledger, service quota, processing scope or source-bound consent. The controller still sends `confirm: true` and the existing source hash only after the explicit consent action. Disclosure rendering, opening and locale changes do not call the recognition endpoint. Counts missing or inconsistent in a response use a dash rather than an invented number. Unavailable OCR keeps the original hidden consent action and visible information/cancel option.

Stable nodes preserve an expanded disclosure across locale/progress updates. Consent buttons reference their own unique, stable description. The helper lives in the existing public `pdf-onboarding.mjs` module; importing it does not mount the old widget or start requests/polling. Independent review caught an initial new-file resource-route omission; moving the helper into the existing module resolved it without widening the fixed public file service or adding release inputs. The final static review has no remaining confirmed P0/P1/P2 findings.

## Verification

- The final related host/portal-reader graph run passed 121 tests, zero failures/skips. It includes the real empty-library chat, retained draft/focus, locale redraw, source-bound consent, upload polling and lazy-reader budget checks.
- Additional PDF locale, shelf-presentation, release-package, copy-inventory/ledger and iOS-release-classifier contracts executed 123 tests: 122 passed, zero failures, one pinned-Vale opt-in test initially skipped. The first targeted command selected the wrong test file and matched no cases; its file-load success is not counted. The corrected command selected the named test in `tests/copy-ledger.test.mjs` with pinned Vale 3.24.0 and passed (1 passed, zero failures/skips); this is not a fresh rerun of the other 122 cases.
- The targeted actual fixed-HTTP asset test passed (1 test), including both card modules and their existing PDF/controller dependencies; the full hosted library/reader build also completed successfully. The first attempt stopped before test execution because the reused dependency directory lacked `commonmark`; no asset response was obtained in that attempt. Dependencies were prepared in this task's isolated artifact before the targeted rerun.
- Four locales × 390/1440 widths: eight baseline and eight final isolated browser cases passed. Both real product card components and styles render the 44-of-123-page synthetic fixture. Each case checks disclosure contents and description linkage, keyboard expand/fold, locale node/open-state retention, unavailable OCR, one explicit synthetic action from each surface, and no horizontal overflow. Final browser runs reported zero JavaScript/console errors and zero foreign requests.

The loopback fixture uses synthetic task data and a local controller stub, with `connect-src 'none'` and no account, original upload, OCR or model endpoint. It is component acceptance, not an authenticated application or provider acceptance. The host integration separately verifies the actual controller's source-bound request. The first fixture setup omitted cover CSS/favicon assets; those setup errors remain in the host artifact and were corrected before the reported baseline/final matrix. They are not classified as product flakiness.

| Locale / width | Before | After |
| --- | --- | --- |
| English / 390 | [before](before-en-390.png) | [after](after-en-390.png) |
| English / 1440 | [before](before-en-1440.png) | [after](after-en-1440.png) |
| 简体中文 / 390 | [before](before-zh-Hans-390.png) | [after](after-zh-Hans-390.png) |
| 简体中文 / 1440 | [before](before-zh-Hans-1440.png) | [after](after-zh-Hans-1440.png) |
| 繁體中文 / 390 | [before](before-zh-Hant-390.png) | [after](after-zh-Hant-390.png) |
| 繁體中文 / 1440 | [before](before-zh-Hant-1440.png) | [after](after-zh-Hant-1440.png) |
| 日本語 / 390 | [before](before-ja-390.png) | [after](after-ja-390.png) |
| 日本語 / 1440 | [before](before-ja-1440.png) | [after](after-ja-1440.png) |

[Before report](before-report.json), [final report](after-report.json), and [source hashes](source-hashes.json) bind the public evidence. Commands, raw logs and fixture sources remain in host task artifact `ai-test-GET-202-upload-consent.IxTq78`.

The global GET-202 copy review remains unfinished. This batch adds no reviewed catalogue decisions: 17 of 2,516 keys are agent-reviewed, 2,499 remain unreviewed; 7,327 literal candidates and 4,398 dynamic references remain unresolved. The requested two nontechnical reader sessions were not run. Screenshots do not establish their feedback or a whole-product copy pass. Website publication remains on the existing user hold; merging these changes alone does not publish them.
