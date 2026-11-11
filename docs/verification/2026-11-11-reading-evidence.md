# Quiet lookup evidence — implementation and local verification

Task base: public main `a5d061c5`. Updated before delivery to public main
`8db694b8`, `4f8a218e`, then `b7457627`; their narration changes are preserved and outside
this PR. The generated copy-inventory digest was regenerated from the combined
sources when resolving its merge conflict.

## Behavior

The existing answer evidence entry is initially collapsed. One expansion shows
ordered lookup receipts and quoted sources without nested disclosures. Actual
authorized results supply book/chapter labels, query text, returned counts,
empty results, partial pages and partial failures. No raw provider errors or
private source payloads enter receipts. Legacy receipts retain generic labels.

Every call has its own ID; overlapping chapter calls no longer replace the
wrong pending record. The existing 48-row window is labelled recent when
truncated. A separate incomplete-evidence fact preserves early failures after
truncation and export/restore, including old failed activity records.

New citation URLs include source version and text layer. Ambiguous legacy
inline URLs do not guess a layer; structured source cards remain available.
In-page navigation requires the actual quoted text to be visible in the right
passage/layer, using the reader's existing DOM observation. Other citations use
the existing version-checked reader route. Modifier clicks, drafts, source and
translation attribution, and account/book permissions remain intact.

## Verification

- Baseline: 188 related tests passed before implementation.
- New receipt, concurrency and UI/navigation tests failed for the expected
  missing behavior before implementation.
- Expanded affected set: 280 passed, then 242 passed with portability and
  annotation regressions included. Final core set: 201 passed, no skips.
- Review regressions covered same-passage/different-layer URLs, passage-level
  display overrides, early failure truncation, old archive failures, and
  non-array legacy activity. These were observed failing before their fixes.
- Copy-ledger tests: 44 passed, one existing skipped test. The historical helper
  uses a narrowly pinned predecessor fixture; production scanning still reads
  current sources. Review ledger/history and the 101 unknown bindings remain
  unchanged. New evidence copy is not represented as human reviewed.
- Actual pinned Vale/textlint checks passed with existing warnings/debt retained.
- Web build passed without increasing public asset budgets. First-paint script,
  public-build, release allowlist and release provenance checks passed.
- Fresh independent review found no remaining actionable issues after fixes.
- `git diff --check` passed.

The first local full verification run encountered an unrelated audio
wall-clock timeout and historical copy-context failures. The audio test passed
on focused rerun; all copy-ledger regressions passed after the historical
fixture fix. The already-failed full run was stopped rather than reported as
passing. Exact-commit PR CI remains the full-suite merge gate.

The first PR CI completed 5,834 tests with 5,826 passes, six skips and two
failures. Both failures had the same cause: the new server evidence module
was absent from the explicit self-hosted release allowlist. Both were
reproduced locally before adding the module. The release import-coverage and
real disposable release startup/restart suites then passed all 11 tests;
the allowlist export check passed with 1,705 files. Because the shared release
manifest changed, the existing conservative CI policy selects every area.

The synced `f9879b89` Web CI passed the full suite, builds and packaged AWS
runtime/PDF checks. Its native job failed only the existing first audio test,
`testAutomaticAdvanceAdoptsAStillPreparingWindowWithoutAnotherRequest`, at its
three-second wait. The simulator logged audio overload during cold startup;
the remaining 18 continuity cases passed. Native code and workflow were
unchanged from the successful `8db694b8` baseline. A failed-job-only retry
preserved Web/catalogue results, then a further target-branch update required
another source sync. The final commit must still pass every selected CI area.

After syncing `b7457627`, the related local run encountered two real-process
startup/restart timeouts while the shared Mac reported load averages above
300. The earlier 11 release/startup checks had passed before this sync. The
run finished with 258 passes, one failure, one timeout cancellation and one
existing skip. Pinned copy lint passed. The timeout results are retained, and
the exact final-commit CI remains required; neither test deadlines nor
assertions were relaxed.

## Rendered interaction

Browser plugin unavailable; used existing local Playwright and Chrome with
fresh isolated identities, public-domain Alice and a synthetic local generator.
No production identity, paid provider or cloud test data was used. Temporary
account/record files were removed after the run.

Passed at 1440×1000 (Chinese paper), 390×844 (Chinese paper), and 1280×900
(Japanese night): meaningful page/answer content, one initially closed entry,
five concrete lookup receipts including an empty result and a failure,
directly visible quotations, version/layer links, actual return to the cited
passage, draft retention, no duplicate generation and no horizontal overflow.
Screenshots were visually inspected.

The isolated fixture deliberately lacks audio and reading-guide providers.
Their 503 responses were recorded separately; no other browser errors or
warnings occurred. These checks do not establish real-provider generation,
Safari, physical iPhone or production acceptance.

## Delivery boundary

This change has no iOS release, new dependency, model request, preview
deployment or direct production deployment. The normal reviewed PR/CI/merge
flow applies. Production remains owned by the existing hourly publisher.
