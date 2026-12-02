# Copy inventory and source-bound review evidence

The JSON and CSV reports in this directory are generated evidence for [GET-202](https://linear.app/getyak/issue/GET-202). The source review records and the report checksum manifest are tracked in Git. The reports contain checked-in repository strings, including protected examples. Run the following command to regenerate them.

```sh
npm run copy:export
```

Two runs with the same source are byte-identical. The inventory binds scanned file paths and SHA-256 hashes with a combined `inputDigest`. The exporter refreshes `copy-inventory.sha256` with the three report hashes. CI regenerates the reports, checks the manifest against Git and uploads the reports with the lint evidence. The local `build/copy/export-receipt.json` records the executing commit.

## What each file says

| File | Content |
| -- | -- |
| `copy-inventory.json` | the one source inventory: four-locale catalogue values with exact `file:line:column` source locations, consumer references, unresolved dynamic references, literal candidates with unique stable identities, parity state and coverage counts |
| `copy-inventory.csv` | one row per catalogue key: `id, kind, file, line, surface, trigger, classification, decision, review, en, zh-Hans, zh-Hant, ja` |
| `copy-candidates.csv` | hardcoded literal candidates (JS DOM assignments, CJK literals, HTML text and `aria-label`/`title`/`placeholder`/`alt` attributes) with `protected` labels and reasons |
| `copy-inventory.sha256` | tracked SHA-256 checksums of all three generated reports |
| `copy-reviewed.json` | the source-bound adjudication record for static literals (see below); three English navigation labels in the current supplement; empty in historical batch A |
| `copy-ledger.json` | source-bound GET-218 catalogue decisions and separately tracked structural evidence; agent attribution, no human approval |
| `../writing.md` | the writing standard these rows are reviewed against |

The lint corpus is generated into `build/copy/<locale>.txt` (git-ignored) together with `build/copy/manifest.json`, which maps **every emitted line** to one stable item id, locale, kind and value SHA256. Before any debt or exception matching, `tools/copy-lint.mjs` recomputes each item's exact bytes from its line range and compares them with the manifest declaration — changed bytes are an inventory failure and can never ride a documented debt binding. The export refuses to run on an empty corpus, parity gaps, duplicate ids or a declared hash that does not match the actual value.


## Integrated source readback (2026-10-27)

Fresh GitHub main is `12e185775c6f0d60fc71cbf2ae5568f0f9db83c2` (merged public PR209; design documents and pure prototype tests only). This independent integration normally merges privacy `9db15ac09283f8090fac6a58a02f03873259f81d` and ledger `f02adb6d128a833972d386c8cfd527c8ddb33240`, preserving both source histories. No previous context hashes or decisions were refreshed. Current generated inputDigest is `e4a326111267eb89bffbe0f52c1328bc33ac13d917ab737a27c7c3a2d70224ea`.

The current scan has **2226 catalogue keys: 15 agent-reviewed / 2211 unreviewed**, and **8904 locale values: 60 reviewed / 8844 unknown**. Exactly 8 old keys / 32 locale decisions reopened after the privacy consumer/source changes: `sample.disclosure`, `sample.disclosureGeneral`, `sample.disclosureNone`, `sample.disclosureMetadata`, `translation.scopeBrief`, `translation.incomplete`, `translation.failed`, `reader.shell.aboutTranslation`. Five new `translation.firstUse.*` keys /20 values remain unknown; source review of privacy behavior does not automatically classify their wording. The original92 maintained decision records are historical scope, not92 current passes.

Static candidates: **4866 total, 3 admitted, 4863 unknown**, including all 132 protected-source candidates; 3134 computed references remain unresolved.19 structural records retain historical verified/current unknown states and stay outside catalogue counts. These are regenerated figures, not fixed denominators. The original556076d snapshot below is retained as history.

## Current supplement and state boundaries

`copy-ledger.json` is maintained source. Its 92 GET-218 catalogue decisions are bound to exact key/locale/value/source, historical record identity and inspected consumer/context hashes. The exporter emits per-locale states for ledger keys and an aggregate agent-reviewed key only when all four locales remain valid. Unchanged value bytes are insufficient when consumer locations or behavior source changes. Missing/stale/cross-key/cross-locale/duplicate evidence reopens unknown in `auditLedger.reopened`; no command silently refreshes it. New keys are counted from the current scan and start unreviewed. Re-review means inspecting the changed behavior, then deliberately updating only the affected binding and explanation. Never bulk refresh hashes to make a count green.

Only the 23 keys / 92 values delivered by GET-218 are connected here. A–F labels classify the historical problem handled by that decision; they do not waive present lint errors. `by: agent`, `humanReviewed: false` and the review scope are explicit. The retained `sample.disclosureGeneral` wording has no established current caller; exposure remains unknown despite its audited wording. The 19 structural decisions retain verified historical references and current unknown states, outside the catalogue denominator.

At the 556076d baseline, the regenerated counts are 2221 keys (23 agent-reviewed / 2198 unreviewed), 8884 values (92 / 8792), and 4863 static candidates (3 admitted / 4860 unknown, 132 protected). EN exports2235 lines and the other locales2232; the three extra EN lines are exact source navigation labels, including HTML entity bytes and arrows. These snapshot numbers are not hardcoded: a later integration, new key or context drift must regenerate totals. See [canonical scope matrix](../verification/2026-10-27-get-202-copy-ledger.md).

## Historical foundation counts and discovery limits (batch A)

- **Historical foundation reviewed catalogue rows: 0.** No rows were individually reviewed in that batch. At that foundation snapshot every catalogue row was `unreviewed` with `classification: unknown`; every candidate was `unknown`. The bounded current supplement above is separate. Context hints (namespace, DOM property, HTML attribute) carry confidence and evidence only — they are not decisions.
- **Candidates are not copy decisions.** A discovered literal is evidence that text exists in source, not proof it is user-visible, unused or safe to rewrite. Regex/AST discovery can never prove complete coverage; global HTML coverage is not complete.
- **Dynamic references stay unresolved.** Computed key lookups and string concatenations are listed with their literal fragments and marked `unresolved`; they must never be read as "unused keys".
- **Parity is enforced.** Four locales must carry identical catalogue key sets; the export fails on any gap or duplicate id.
- **Protected-source hints** identify code-like keys/identifiers (containing `.`, `_`, `-`, `/` or digits), pathnames, URLs and recognizable quotations. Plain UI labels such as "Close" are not automatically protected. These heuristics cannot identify every book title, author, quote, numeric limit or legal fact: individual adjudication must preserve those facts even when no hint exists. Hints do not grant lint immunity; alerts remain visible. No product copy or source material is rewritten in batch A.

## Reviewed static literals (`copy-reviewed.json`)

The plan requires the corpus to contain all catalogue copy **plus explicitly reviewed static UI literals**. A candidate can only join the corpus through an explicit entry in `copy-reviewed.json` that binds its exact candidate id and original value SHA256 and names locale, `by: agent`, the full containing source SHA256, surface, trigger, a concrete rationale and `state: "reviewed"`. The exporter hashes the actual static value before writing any corpus files. Stale hashes, unknown candidates, duplicates, missing rationale, protected source material (quotes/paths/URLs/author text) and any non-`reviewed` state are rejected. Unknown candidates never enter the corpus automatically and never become waivers.

The CLI requires the default `docs/copy/copy-reviewed.json` or an explicit `--reviews <file>` to exist and contain a valid `reviews` list. An empty list is an explicit decision; a missing file or missing option value is an error. The library API retains its optional empty reviews list for isolated callers.

The historical foundation adjudicated **zero** static literals: all 3726 discovered candidates (including the 90 protected-source rows) remain `unknown` in the coverage counts, and the corpus covers catalogue copy only.

## Debt and exception bookkeeping (manual only)

- `tools/copy-lint-debt.json` — frozen **existing wording debt** captured against the accepted GET-201 source revision (`43187d0ecaa63aa6575700677744c7cf4b3d099e`). Each entry binds item + locale + rule + value SHA256 and is labelled `existing-debt`/`unreviewed`. Every lint run re-validates these bindings against the frozen revision through git object reads, so newly worded T1 can never add itself to the baseline.
- `tools/copy-lint-allowances.json` — **narrow justified exceptions** only: exact item + locale + rule + value hash + concrete reason + review location. Intentionally empty: there are currently no justified lint exceptions. The three English navigation labels are static admissions in `copy-reviewed.json`, not allowances.

Maintenance rules:

1. Fixing debt wording: change the copy, watch the lint fail on the stale binding, then prune that one entry in the same change. This is the reduction path; it is manual on purpose.
2. Adding an exception: only after individual review, with a concrete reader-facing reason. The entry is bound to the exact value hash: any later edit re-opens review automatically.
3. There is no regeneration or bulk-refresh command anywhere. A tool that could re-record current violations as debt would erase the audit trail, so none exists.

## Historical foundation numbers (2026-10-21, not current totals)

- catalogue keys: 2067 (four locales complete, 8268 locale values)
- export: 2078 lines per locale (11 values carry internal line breaks); 0 reviewed static literals appended
- reviewed catalogue rows: 0 — deferred to batch B
- unreviewed literal candidates: 3726 (90 labelled protected source; 3726 unique identities)
- unresolved dynamic references: 2610
- existing-debt bindings: 348 (394 raw T1 alerts; EN 54 / zh-Hans 130 / zh-Hant 126 / ja 38)
- justified exceptions: 0
- retained warnings on a passing run: 1882 (T2/T3 evidence, never dropped)

The full four-language audit, site-wide interaction/visual coverage, native-language review and human studies remain unfinished; see `docs/writing.md`.

## Historical regression fixture (2026-11-11)

`fixtures/2026-11-11-pre-sidebar-context.json` pins four source hashes and two
consumer lists from public main `3793ac18`, with a fixed content digest. Only
historical supplement tests consume these values; production inventory,
export, ledger application and lint still read actual source bytes.

The reader/sidebar update reopens 41 previously reviewed locale bindings due
to source or consumer changes. The original 60 unknown bindings remain unknown.
No registry record, review evidence or wording was renewed to suppress this
drift. A separate integration test scans the actual checkout and verifies all
101 unknown bindings, unchanged value/evidence hashes and the exact new pairs.

The reading-evidence update additionally pins the unchanged historical
`portal.empty.uploadHelp` consumer locations and the pre-change
`server/reader-chat.mjs` hash in
`fixtures/2026-11-11-pre-evidence-consumers.json`, from public main `a5d061c5`.
Only the historical supplement helper consumes this fixture. Current-source
scanning still reads the actual receipt implementation and reports context
drift; no copy approval, predecessor record or review evidence is renewed.

## Global reading context (2026-11-12)

Global reading retains the preceding context and four renamed AI labels in
`fixtures/2026-11-12-pre-global-reading.json`, sourced from public commit
`21abc33a`. Only dated historical tests restore these source hashes, consumer
locations and preceding values. The current-source test checks the expanded
set of unknown bindings, including the independently preserved cached-audio
fixture. Production collection, ledger application and lint read current
sources. No existing review record or human approval is renewed.

## First-use privacy review (2026-11-10)

The [first-use review](../verification/get-202-first-use/README.md) adds twenty individually inspected decisions for five existing labels across four locales. These preserve the current wording and bind the actual translation trigger as well as the labels. The earlier GET-218 records remain historical evidence. Current generated counts, reopened contexts, unknown surfaces and nontechnical-reader feedback remain separate; this addition does not complete GET-202.

### Explicit catalogue review revisions (GET-202, 2026-11-10)

An optional `catalogueRevisions` array preserves a new review of a previously bound key/locale without mutating `catalogueReviews`. A revision carries the normal evidence, value, agent review and source-context binding plus `supersedesSha256`: SHA-256 of `JSON.stringify` of the exact preceding record for the same key and locale. Original records remain immutable. Revisions form one ordered linear chain per unique base pair; missing/ambiguous predecessors, forks and invalid revisions poison that pair instead of falling back to an older approval.

Every revision's identity, referenced evidence and agent adjudication must remain intact, including intermediate nodes followed by later reviews. Its context must have a valid shape and digests; historical source bytes are allowed to drift. The effective final record separately passes the existing current-value, consumer-location and source-byte checks. Thus a fresh contextual review can renew valid old evidence, while a later valid review cannot conceal a malformed intermediate revision.

`auditLedger.superseded` retains predecessor identity, hash, historical-evidence verification and the replacing record pointer. These rows never count as current approval. `catalogueRecordCount` counts all base and revision rows; `effectiveCatalogueRecordCount` counts base identities before current-source validation. `reopened` identifies revision rows with their collection as well as index. Registry schema version remains 1: legacy ledgers without the optional array still work, while malformed revision collections fail closed. Independent agent adjudication is never labelled human approval, and revisions do not create lint allowances.

The cached-resume update pins only the predecessor `app/book-audio-playback.mjs`
bytes in `fixtures/2026-11-12-pre-cached-resume-context.json` for historical
supplement tests. Production collection, ledger validation, export and lint
still use physical source bytes. The four unchanged audio labels reopen
sixteen locale bindings after the behavior change; no review record or
evidence was renewed. The current-source integration checks these pairs
in addition to the existing sidebar drift, preserves all earlier unknowns,
and verifies the original wording and evidence hashes.
