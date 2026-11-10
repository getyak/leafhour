# GET-486 Web consent and listening contracts

This supplement records source inspection and bounded host verification. Browser, real-account, real voice-provider and native acceptance are recorded by the main task separately; these records do not establish Japanese voice playback or human language approval.

The latest frozen-source checkpoint passed export, 79 targeted copy/guide tests, actual four-language lint and all 11 CLI canaries. It has 251 reviewed locale values and retains the same 60 historical unknown decisions. The final source digest and logs are recorded under “Final legacy-cache alignment checkpoint” below; earlier checkpoints remain historical evidence.

## Changes and review scope

`app/privacy-contract.mjs` is admitted once in the release manifest and served at the exact `/privacy-contract.mjs` asset path. Both the external consent module and the reader conversation can resolve the same pure contract. The existing reader bundler policy and 320 KiB startup budget are unchanged.

[copy-decisions.json](copy-decisions.json) adds 43 individually attributed agent decisions:

- 12 new base records: `guide.consentRequired`, `guide.allowAndPrepare` and `audio.queued`, each in English, Simplified Chinese, Traditional Chinese and Japanese.
- 8 linked revisions retain the two existing four-language first-chapter consent labels after the listening owner changed.
- 7 linked revisions retain existing Japanese companion labels after automatic messages began declining consent prompts quietly.
- 16 linked revisions retain four existing four-language record-import outcomes after the portal's exact asset map changed. The staged validation, submission and reread behavior was inspected; the static mapping changes no import operation.

Every new record binds exact value bytes, actual consumer locations, inspected source hashes and the relevant trigger. Each renewal retains its exact predecessor hash and records changed source files. Existing private/user wording, source passages, translations and runtime data were not rewritten by this supplement.

All inherited 295 base records, 314 revisions and 19 structural decisions remain intact. `git diff --minimal -- docs/copy/copy-ledger.json` shows only the two array append locations; the default diff algorithm may align repeated record fields poorly. Tests verify the inherited arrays' serialized hashes. The 60 previously unknown locale decisions remain exactly unknown, and all 19 structural decisions retain current state `unknown`.

## Verification

| Check | Result |
| --- | --- |
| Before: `node --test tests/copy-ledger.test.mjs tests/chat-upload-boundary.test.mjs` | 34 pass, 4 fail, 1 skip. The reader rejected the unlisted privacy contract; three ledger tests detected the changed source context. |
| Intermediate check after the asset fix and first 15 renewals | Reader startup boundary passed; ledger checks correctly detected 16 additional import-outcome bindings to the changed portal. These received separate inspected revisions. |
| Final: same command, including the new exact-scope regression test | 39 pass, 0 fail, 1 skip. The existing optional pinned-Vale integration case was skipped because `LEAFHOUR_VALE_BIN` was not supplied. This is not a lint pass. |
| Synthetic local HTTP probe | Exact privacy asset returned 200 with JavaScript content type and source-identical bytes. `/privacy-contract-private.mjs` and `/server/account-privacy.mjs` returned 404. Temporary server and synthetic data were removed. |
| Two exports through `collectCopy`, `loadCopyLedger` and `exportCopy` | All four locale corpora and manifests were byte-identical. Outputs stayed in the task artifact directory; tracked inventory files were not regenerated. |
| Scoped `git diff --check` | Passed. |

The initial export snapshot has 2,524 catalogue keys, 10,096 locale values, 44 fully reviewed keys and 247 reviewed locale values. These are measured counts; other keys and values remain unreviewed. It contains one previously admitted static literal, without adding new literal admissions or lint allowances.

Initial input digest: `fc44030715d23e3d3060148edc4b6e8a0e1a9d2134a51d900e8bd217d697eac3`.

Initial manifest SHA-256: `12a9f5f8667a12fc466428936b6a96661a6503890307eb72748aa647f5ee8614`.

The task artifact directory retains the raw logs with these SHA-256 digests:

| Artifact | SHA-256 |
| --- | --- |
| `web-contracts-before.log` | `28820be12d353d06e0c513d7236ec6d801e59653991cfec9e172860b5b7b1c93` |
| `web-contracts-after.log` | `e395bffc3250a182c171b7943c004f41139ed4c152253f6eaa3f2e21d904dfee` |
| `web-contracts-final.log` | `e3ab1237a05e71a56214bf6c70321ff2d224b70c71c4e9834453075740a95fa3` |
| `web-static-contract-probe.log` | `cce41971eb7aaa2d0bb5589c528e05f23266d4417640a1634c20816c52836dd4` |

## Actual pinned lint and canary gates

The subsequent gate run used the main task's fresh `build/copy/manifest.json` with the same input digest. The real installed tools were Vale 3.24.0 and textlint 15.8.0, with prh 6.1.1 and the Japanese technical-writing preset 12.0.2. No lint configuration, debt, allowances, product wording or catalogue review records changed for this run.

`node tools/copy-lint.mjs --manifest build/copy/manifest.json --report <artifact>/get486-copy-lint-report.json` passed with no tool/config/inventory problems, no new T1 and no stale bindings. The script runs Vale over English and both Chinese corpora, and textlint over Japanese. Raw CLI exit 1 reflects the retained documented T1 debt; the existing exact-binding gate classified it and passed without suppressing alerts.

| Corpus | Raw alerts | New T1 | Documented debt | Retained warnings |
| --- | ---: | ---: | ---: | ---: |
| English | 184 | 0 | 58 | 126 |
| Simplified Chinese | 369 | 0 | 134 | 235 |
| Traditional Chinese | 358 | 0 | 122 | 236 |
| Japanese | 1747 | 0 | 38 | 1709 |
| Total | 2658 | 0 | 352 | 2306 |

`node tools/copy-canaries.mjs` exited 0 with all 11 real-CLI cases passing. These include English/Chinese/Japanese T1 blocking, retained warnings, clean control, a narrow synthetic exception, changed-value rejection, protected quote/path preservation, Japanese prh severity-downgrade blocking, and missing/malformed-tool failure closure. The synthetic exception exists only inside the canary fixture; the product gate applied zero exceptions.

The previously skipped optional ledger case was then run with the pinned Vale path and its exact test-name pattern: **1 pass, 0 fail, 0 skip**. It exercised both the admitted static-UI T1 negative and clean control. A fresh ledger scan still reports 247 reviewed locale values, the same 60 reopened decisions and the same input digest.

| Artifact | SHA-256 |
| --- | --- |
| `get486-copy-lint.log` | `6c61c3ad27b9dee92322efc56be160cda05edb9d92002481a559d9b03c798c25` |
| `get486-copy-lint-report.json` | `59c6034ae0bb3d6ea50fd1a34c3e69e48f3a29465e43734ec1e07c5d31b20ea2` |
| `get486-copy-canaries.json` | `6f64aa76a51f1b26609f511fb91be0c34034d15c38479642c53b9f343e71384a` |
| `get486-pinned-vale-ledger-test.log` | `e08f10d9a4eda2666e7703409abfc4fb371a9c72128a969dd7ffb46989e7a715` |

## Source-language and exact-consent rerun

Two subsequent source changes received separate linked evidence rather than replacing the first 43 decisions:

- [source-language-copy-decisions.json](source-language-copy-decisions.json) preserves 32 locale decisions for eight existing keys after the private-list source-language correction. Each binds the unchanged label, its exact predecessor, the current library service, the pure source-language heuristic and reading-language projection. The existing `translation.scopeBrief` uncertainty remains unresolved.
- [consent-revision-copy-decisions.json](consent-revision-copy-decisions.json) preserves eight guide and seven Japanese companion decisions after the controller began validating the consent revision itself and the conversation adapter retained that revision in its error. Missing/stale revisions remain unconfirmed; only a genuine current refusal exposes the deliberate consent action.

At this checkpoint the ledger contains 307 base records and 392 revisions, with all prior records intact. It still has 247 reviewed locale values, 60 reopened historical decisions and 19 structural decisions whose current state remains unknown.

The fresh `npm run copy:export` exited 0. The first targeted test run reported 50 pass / 1 fail: an assertion compared a verified historical guide consumer position with the new source position. The test now distinguishes verified immutable predecessors from exact current bindings; every effective review must still match current consumer positions and source hashes. The follow-up run of `tests/copy-ledger.test.mjs` and `tests/source-language.test.mjs`, with pinned Vale enabled, passed **51/51 with no skips**. No product change was made to resolve that assertion.

The actual lint gate passed again with 0 new T1, 0 stale debt/allowances, 0 applied exceptions, 352 documented debt alerts and 2,306 retained warnings. All 11 real-CLI canaries passed with exit 0. Existing corpus wording and lint policy stayed unchanged.

Checkpoint input digest: `c1d44706462350355e206083b00262cc29baa15f527fad59f715c7b57c688741`.

Checkpoint manifest SHA-256: `b33b183e64c32a928df4a2b569d94f617f8dc67c4372da0f222d33421c909a5e`.

| Artifact | SHA-256 |
| --- | --- |
| `get486-copy-export-final.log` | `509b5fc47633be296f0454f98eabff4a09ca80fbfef893dda7f5c74ba6d84f01` |
| `get486-copy-ledger-source-final.log` | `7118f09b0cc510d7b34aff70e08c0d24420d5da82c4bc67fbd18c563e072611e` |
| `get486-copy-ledger-source-final-green.log` | `0aac4a7e3246ae500336110b03a1b5a091b65b890572564e4d6fdbe68ee0844e` |
| `get486-copy-lint-final.log` | `6c61c3ad27b9dee92322efc56be160cda05edb9d92002481a559d9b03c798c25` |
| `get486-copy-lint-report-final.json` | `59c6034ae0bb3d6ea50fd1a34c3e69e48f3a29465e43734ec1e07c5d31b20ea2` |
| `get486-copy-canaries-final.json` | `509edc9cf4355ba04a5ff50c5d78be9344593e532b7011b23e2547a029c025b1` |

The scoped read-only review of `app/source-language.mjs` and the changed normal private-list path found no P0/P1. Kana uses Unicode `Script`, including half-width Katakana; common Chinese punctuation is not Japanese evidence. Private source/overlay reads remain under the authenticated user's hashed directory, anonymous lists use public rows, and `metadataOnly` returns before the new inference. Public catalogue metadata retains its existing precedence. The new expression does not write source files, indexes or progress.

The heuristic still uses a bounded sample and does not establish the language of every mixed-language or Han-only book. An older `metadataOnly` snapshot can retain its stored guess; the normal-list correction is deliberately not persisted. The source-language test's synthetic provider verifies language metadata only and is not real Japanese speech-provider acceptance.

## Continued-audio checkpoint

[audio-continuation-copy-decisions.json](audio-continuation-copy-decisions.json) adds four individually reviewed locale values for `audio.nextPreparationFailed` and twelve exact context renewals for the two first-chapter consent labels and queued-audio status. The new message is limited to an edition error while a ready current clip already has media. It reports the later preparation failure and says downloaded clips remain playable; it does not assert that the player is actively playing or that the next audio is ready. A failed requested resume preserves the failure message. Initial failures without usable media retain the original failure/retry path.

This final addition preserves every preceding record and adds no lint allowance or private/runtime content. Across the four evidence files, GET-486 now contributes 16 base records and 90 linked revisions. The complete ledger has 311 base records and 404 revisions; the 19 structural records remain historical/current unknown.

The final frozen-source verification results are:

| Check | Result |
| --- | --- |
| `npm run copy:export` | Exit 0; 2,525 catalogue keys, 10,100 locale values, 45 fully reviewed keys and 251 reviewed locale values. One existing static literal admission; no new admissions. |
| Pinned-Vale `node --test tests/copy-ledger.test.mjs tests/source-language.test.mjs` | 51 pass, 0 fail, 0 skip. Exact original/preceding record hashes, latest consumers and source files are checked; all 60 historical unknown decisions remain identical. |
| Actual four-language `copy-lint.mjs` | Exit 0; 0 new T1, 0 stale bindings, 0 applied exceptions, 352 retained debt alerts and 2,308 retained warnings. |
| Actual `copy-canaries.mjs` | Exit 0; all 11 cases passed. Only this run's completed synthetic fixture directory was removed after saving its receipt. |
| Scoped `git diff --check` | Passed. |

The two additional warnings are the new Simplified/Traditional Chinese status phrases `暂时无法` and `暫時無法` under `Leafhour.ToneT2Zh`. They remain visible as T2 warnings; no rule was downgraded and no exception was created. English and Japanese lint results remain 0 new T1, with their original retained debt/warning counts.

Continued-audio input digest: `57b7f14187af0d668083e1b49122745c41b48684c60b391edbdf425e3b613811`.

Continued-audio manifest SHA-256: `4b3396b0b2c2e10d10f5ab150c77d01df3195928e9b0f6a5b2355f98fce8bf2f`.

| Artifact | SHA-256 |
| --- | --- |
| `get486-copy-export-final-audio.log` | `c05f36efa06f1d3305537ac9ed9c45d1fe93c9745d28707305f54a62a83c94a2` |
| `get486-copy-ledger-source-final-audio.log` | `347e0a0409c1c7e0111f28d65a86825953cca03af90629c606fc441280b18dbb` |
| `get486-copy-lint-final-audio.log` | `73cccc543546b7182c50751cbda27cf610fa53d107c6e010e3dd3218c21a167d` |
| `get486-copy-lint-report-final-audio.json` | `b5ced9e784f8bfd25bbd116c7d7d811e4582559c1e3acf1d6dd5d6ba093ac855` |
| `get486-copy-canaries-final-audio.json` | `36eb4339de7d9c3488f4ed35d00c4cb229294889c28ac243a7f9449e6ea0bc0a` |

## Guide-language/cache checkpoint

[guide-language-copy-decisions.json](guide-language-copy-decisions.json) appends eight existing four-language guide decisions after the generator, cache service and browser cache validation changed. It preserves all earlier labels and review records. No new UI key or blanket review was added.

The generator and shared language-check contract live outside the copy inventory's app/server/api scan. Their exact hashes are included separately in each new evidence record and independently read/checked by the ledger regression test. This binds the actual behavior dependencies without widening the inventory or treating uninspected strings as reviewed.

The scoped independent review found no P0/P1 in guide cache, reference or uncertain-attempt handling:

- A legacy local guide without `languageCheckVersion: 1` goes through read-only server view before display. A correct older server cache receives only a derived marker; its id and durable bytes stay unchanged and no model request is made.
- Obvious wrong-language prose is rejected after the generator's one bounded request. Stored wrong-language prose is retained but view reports failed; default ensure does not regenerate it. Only explicit retry can claim replacement.
- Preparing, leased, unknown and expired uncertain replacement attempts are not reclaimed or retried automatically or explicitly. Proven completed invalid output can become failed and permit a later deliberate retry.
- Successful replacement atomically archives the old value and writes a new nonce-based id. Old and new references retain separate AI prose and remain bound to account, book, content version, source kind and locale. A cold service can still resolve the old reference; another owner cannot.
- Requested locale is an explicit system instruction. The language check is conservative, preserves literal quotations found in authorized source context, and is not full linguistic or human acceptance.

All verification used synthetic injected generators/stores. No actual model was called and no real guide cache or reading history was migrated by this subtask.

| Final check | Result |
| --- | --- |
| `npm run copy:export` | Exit 0; 2,525 keys / 10,100 locale values, 45 reviewed keys / 251 reviewed values; the same 60 historical decisions stay unknown. |
| Pinned-Vale copy-ledger + reader-guide + guide-generator + guide-lifecycle tests | 78 pass, 0 fail, 0 skip. |
| Real four-language lint | Exit 0; 0 new T1, 0 stale bindings, 0 exceptions; 352 debt alerts and 2,308 warnings retained. |
| Real CLI canaries | Exit 0; all 11 cases passed. Completed synthetic fixture directory removed after preserving the receipt. |
| Final source readback / scoped diff check | Export digest matches current scanned sources; diff check passes. |

Across the five evidence files this supplement contributes 16 new base records and 98 linked revisions. The complete ledger has 311 base records, 412 revisions and the same 19 structural records. No inherited base, predecessor, unresolved decision or structural evidence was rewritten.

Guide-language input digest: `f443d809f11dd7e957121902228b150b00d81efd85906a2d78ea9f475aa561d5`.

Guide-language manifest SHA-256: `826206c66046ec7947142bb2fd885fb62d19ff904957f89cbbdfcf39cc4d5e46`.

| Artifact | SHA-256 |
| --- | --- |
| `get486-copy-export-final-guide.log` | `28b0c2ce7b810f7b43d736ba58b8344359a4c9e8143edad011da7f4f20ed22a6` |
| `get486-copy-guide-lifecycle-final.log` | `b62913ce37752f7ed13f4a1377b690cd57567b9019c7390e45684ec26b8d1c7d` |
| `get486-copy-lint-final-guide.log` | `73cccc543546b7182c50751cbda27cf610fa53d107c6e010e3dd3218c21a167d` |
| `get486-copy-lint-report-final-guide.json` | `b5ced9e784f8bfd25bbd116c7d7d811e4582559c1e3acf1d6dd5d6ba093ac855` |
| `get486-copy-canaries-final-guide.json` | `352bfafea3d478bf1132d96a10ac762513d8bcb042f9e68bae30a4b49a2ac3aa` |

## Final legacy-cache alignment checkpoint

[guide-legacy-cache-copy-decisions.json](guide-legacy-cache-copy-decisions.json) appends eight exact guide-owner revisions for the browser's remaining legacy-cache boundary. A structurally valid current-target local guide without a supported language-check marker is recognized as prior evidence. If server view returns missing, ordinary opening performs only view, retains the local original and offers deliberate retry. Explicit retry may prepare; an unknown result remains read-only. A genuinely new missing book retains its existing authorized first-prepare path. No UI copy changed.

The scoped Web/Native source and fixture review found no P0/P1. On Native, `ReadingGuide.isValid` remains independent of the optional marker so old records and citation ids stay readable; `isLanguageChecked` accepts version 1 only. Display reuse checks the marker, locale, book and source after account/version-scoped record loading. Request/response paths recheck account and generation identity around awaits. The retry intent preserves the old guide and dismissed state until a checked replacement succeeds. The cached-guide/remote-missing guard and the prior attempted flag both prevent automatic replacement. These are code/test inspections; this subtask performed no Native build or Simulator run.

The final Web verification passed:

| Check | Result |
| --- | --- |
| Fresh `copy:export` | Exit 0; 2,525 keys / 10,100 locale values, 45 reviewed keys / 251 reviewed values; 60 historical unknown decisions unchanged. |
| Pinned-Vale copy-ledger/controller/generator/lifecycle tests | 79 pass, 0 fail, 0 skip, including the old-local-guide plus missing-server-row case. |
| Real four-language lint | Exit 0; 0 new T1, 0 stale bindings, 0 exceptions; 352 debt alerts and 2,308 warnings retained. |
| Real CLI canaries | Exit 0; all 11 cases passed. Only this run's completed synthetic fixture directory was removed. |
| Final source/dependency readback and scoped diff check | Passed. |

Across the six evidence files this supplement contributes 16 new base records and 106 linked revisions. The complete ledger now has 311 base records and 420 revisions. All predecessor records and the 19 historical/current-unknown structural decisions remain intact. No real model call, guide-cache migration or CI operation was performed by this subtask.

Final input digest: `9fc1a32ff43df8995093495f8127994cee630d4789429cea13fceaeb5400dec8`.

Final manifest SHA-256: `f7c0dbc8ed699f6efa1c81ac53d02fd17ea25d3843b44cb8944e7736287521ed`.

| Artifact | SHA-256 |
| --- | --- |
| `get486-copy-export-final-legacy.log` | `28b0c2ce7b810f7b43d736ba58b8344359a4c9e8143edad011da7f4f20ed22a6` |
| `get486-copy-guide-lifecycle-final-legacy.log` | `12c4405b9687bea92daa2612e36f12b000a03fffb706586563ff3ed225266082` |
| `get486-copy-lint-final-legacy.log` | `73cccc543546b7182c50751cbda27cf610fa53d107c6e010e3dd3218c21a167d` |
| `get486-copy-lint-report-final-legacy.json` | `b5ced9e784f8bfd25bbd116c7d7d811e4582559c1e3acf1d6dd5d6ba093ac855` |
| `get486-copy-canaries-final-legacy.json` | `a577d3e1c8b027f63bc8c4443015404f4ceff62f0a71a76dcecad0f079d8708e` |
