# Reader typography wording — GET-202

The English Kai typeface is now named “Kai script”, rather than “Regular (Kai)”, in the reader and new-book defaults. The advanced disclosure says “More typography options”. Chinese and Japanese labels already describe these controls accurately and are preserved.

The advanced section no longer repeats a paragraph about font hosting and English word spacing. Every word-spacing slider already names English in its label. The deleted Traditional Chinese helper also incorrectly described font delivery as device-only. This change removes redundant interface text; font delivery, fallback, privacy and licensing behavior remain unchanged. Static English reader fallbacks match the catalogue.

## Decisions and scope

`copy-decisions.json` contains eight individual agent decisions for two visible keys: two English rewrites and six preserved values. `structural-decisions.json` separately records deletion of the helper and its four original values; the removed key has no remaining app or test references and does not count as an admitted reviewed key. Independent English, Chinese and Japanese agent language reviews were performed. No human review is claimed.

The exported inventory contains 2,515 catalogue keys, with 24 agent-reviewed and 2,491 unreviewed. It retains 160 historical/current locale decisions: 96 currently reviewed and 64 explicitly reopened by context drift. The 19 earlier structural records remain unknown; this batch does not silently approve them. Of 7,327 literal candidates, one existing admission is reviewed and 7,326 remain unreviewed, including 140 protected candidates. The 4,398 dynamic expressions remain outside catalogue review. This batch also corrects the preceding upload evidence README's historical reopened-row typo from 84 to the actual 64.

## Verification

- Final affected host run: 171 passed, zero failed or skipped, including the existing ledger integration extended for the eight new entries and the reader, typography, font-delivery and first-paint contracts. Earlier product-tree groups passed 66 and 42 tests; those groups are not added again to the final count.
- Full site build passed: 53 portal modules, 375,562 bytes. Pinned Vale 3.24.0 and textlint 15.8.0 passed over the full current corpus: zero new errors, 2,294 warnings and 357 existing debt alerts. No debt or allowance changes.
- Reader baseline and final matrices each passed 16 synthetic cases: four locales × 390/1440 × basic/advanced. Actual controls select Kai, expand the disclosure and change English word spacing by keyboard from 0 to 0.02, producing 0.42px computed spacing. No horizontal overflow was observed.
- Library baseline and final matrices each passed eight synthetic cases: four locales × 390/1440. The actual menu, settings tab and typeface choice chip save `fontFamily: kai` once through the stubbed preferences API. This establishes the control behavior against the fixture, not account persistence.
- Both final matrices reported zero page errors, console errors, foreign requests or unknown API requests. All API calls were intercepted in the actual local portal/reader; no real account, external provider or offline capability was tested.

The reader baseline used the pre-change catalogue and actual page. The library baseline was captured with only its English Kai label temporarily restored to the pre-change value; reader-only changes do not render in that surface. The final server was restarted after the upstream merge and source changes, then both final matrices were captured again. Initial attempts using hidden entry points and the superseded short-helper experiment are retained privately and are not acceptance results.

`comparison.html` contains 24 before/after pairs; all 48 PNGs visibly identify the synthetic fixture. Browser reports, source hashes (including unchanged typography CSS) and lint counts accompany the images. The registry binds actual consumer/controller files; auxiliary CSS hashes do not expand its source-input contract.

The five-second agent check answers “choose the typeface” on the basic view, “adjust additional typography” on the advanced view and “choose the default typeface for new books” in the library. The labels name concrete controls and make no reading or font-quality promises. Agent language review, read-through and these contextual checks do not replace the two nontechnical readers or native-speaker human acceptance required by the full issue. Remaining catalogue/literal work keeps GET-202 open.

This batch has no native binary change. Conservative CI still selects native checks because the verification files include non-Markdown paths. Web publication remains under the existing GET-314 hold. CI, merge, publication and physical-device acceptance are separate states.
