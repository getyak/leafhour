# Settings save feedback — GET-202

A lost response does not establish whether a preference write reached the server. Reading preferences and new-book defaults now say that saving could not be confirmed, retain the current choices and name the available retry. The Japanese help now distinguishes choosing a translation from generating one and from evidence that a person reviewed it.

## Scope and decisions

`copy-decisions.json` contains twelve individual agent decisions for three currently reachable keys: `prefs.saveFailed`, `reader.defaults.failed` and `prefs.help`. Nine locale values were rewritten; the English, Simplified Chinese and Traditional Chinese help values were preserved. Independent English, Chinese and Japanese agent language reviews checked the actual button labels and consumer behavior. No human review is claimed. Product changes are limited to four catalogues; save controllers, permissions and provider behavior are unchanged.

The initially considered `prefs.skipFailed` is explicitly excluded. The current portal hides `reading-setup-invite` and does not call the exported `mountReadingSetupInvite` helper. An initial four-state scout timed out at this hidden entry; it was retained privately, not force-shown or counted as acceptance. Its catalogue values and review status remain unchanged.

The regenerated inventory contains 2,515 keys: 27 agent-reviewed and 2,488 unreviewed, with 108 currently reviewed locale values. All original 160 catalogue records and 19 structural records remain intact. Eight new save-feedback records and four explicit help revisions produce 172 stored records: 108 current, 60 reopened and four superseded. The structural records remain unknown. Of 7,327 literal candidates, one existing admission is reviewed and 7,326 are unreviewed, including 140 protected candidates; 4,398 dynamic expressions remain outside catalogue review. These counts do not establish whole-site or human acceptance.

## Preserving review history

The four help keys already had GET-218 decisions whose source context had drifted. Optional `catalogueRevisions` records renew them through the exact SHA-256 of the previous key/locale record, rather than overwriting old evidence or adding ambiguous duplicates. The original record objects are preserved. See the additive history contract in `docs/copy/README.md`.

Every revision must have intact identity, evidence, agent adjudication and context schema. Only the effective final node must match the current catalogue, consumer locations and source bytes: valid historical context may drift over time. Missing predecessors, duplicate bases, cross-key/locale links, forks or invalid intermediate revisions leave the pair unknown, with no fallback to an older approval. Superseded rows remain visible separately; their historical evidence status checks the referenced record hash, key, locale, catalogue file and value hash. They do not count as current reviews or lint allowances.

Independent review found an initial P2 where a valid successor could conceal a damaged intermediate revision. It was fixed before submission and independently re-reviewed clean. Seventeen revision tests cover source renewal, evidence loading, linear history, invalid/forked chains and malformed collections, including three damaged-intermediate cases followed by valid successors and a valid historical-context renewal case.

## Verification

- Final affected host run: 198 passed, zero failed or skipped, using explicit pinned Vale/textlint paths. It covers the copy inventory/export/ledger/lint/installation contracts and real reading-preference, reader-setting, retry and choice-control tests. The first affected run had 197 passes and one failure because an existing autosave assertion still required the old false “not saved” wording. That assertion now requires uncertainty about saving and rejects the false claim. The failed run is preserved privately; it is not counted as success.
- Full site build passed: 53 bundled portal modules, 375,562 bytes. This build verified the final product catalogues; subsequent changes only hardened the non-product ledger engine and its tests. No new native binary is produced by this batch.
- Pinned Vale 3.24.0 and textlint 15.8.0 passed over the full current corpus: zero new errors, 2,298 warnings and 357 existing debt alerts. No debt or allowance changes. Warnings are not approvals.
- Formal before and after matrices each passed 24 synthetic cases: four locales × 390/1440 × library save / reader defaults / help. All API calls were intercepted in the actual local portal and reader; every screenshot visibly identifies the synthetic fixture. No real account, external provider, offline capability or human acceptance was tested.
- Each failure stub first stores the preference snapshot and increments its own revision, then aborts the response. This models uncertain delivery in a fixture; it does not prove real backend persistence. The library keeps the selected Kai choice and enables “Save again” after exactly one stubbed reading-preference POST. The reader keeps this book's settings unchanged and enables the existing new-book-default action after exactly one stubbed reading-preference POST. Help cases make no reading-preference POST; the intercepted session-activity POST still occurs. No horizontal overflow was observed.
- Each formal phase has 16 expected `net::ERR_FAILED` console errors from the two injected failure states, with zero page errors, foreign requests or unknown API requests. The baseline reproduces the old overconfident failure wording; the final server was restarted after catalogue changes before final capture.

`comparison.html` contains 24 before/after pairs and all 48 original PNGs. Browser reports, current source hashes and full-corpus lint counts accompany them. Earlier setup/scout failures and diagnostic test runs are retained privately and excluded from the final acceptance totals.

The five-second agent check answers “retry saving these choices” on library failure, “retry using these settings for new books” on reader-default failure, and “choosing a translation neither starts generation nor establishes human review” in help. Independent agent review and synthetic browser checks do not replace the two nontechnical readers or human language acceptance required by GET-202. Remaining whole-site copy and known separate reader/import issues keep the issue open.

Conservative CI still selects all areas for non-Markdown verification files. Web publication remains under the existing GET-314 hold. Local verification, current-head CI, normal merge, automatic publication decisions and actual device/account acceptance are separate states.
