# English and Japanese web reading flow verification

The interface follows the selected site language. Original books, private metadata, personal notes, stored translations and reading choices keep their language and ownership. Homepage defaults demonstrate English → Chinese, English → Japanese, and Chinese → English. Original excerpts and illustrative AI translation drafts are labeled separately.

## User-visible changes

- English and Japanese public book identities, chapter navigation, descriptions and edition disclosures use localized editorial presentation. All 64 public editions have English/Japanese descriptions and scope notes; exact original baselines protect personal or AI overrides.
- English homepage prioritizes three Chinese originals and an English interpretation of a real Laozi excerpt. Four previously prepared English audio editions remain available in a disclosure. Japanese and Chinese pages keep an English original with their own interpretation. The original book text and existing audio are unchanged.
- First HTML and enhanced examples agree. A compact native language selector changes examples only after an explicit choice. Source links retain the actual Alice or Laozi passage ID. English/Japanese localized layout examples replace Chinese-interface image presentation and identify themselves as examples.
- Japanese product copy distinguishes highlights, annotations, squirrel reading support, daily reading notes and gift letters. Fonts follow actual text language and preserve chosen reading families. Narrow Japanese headings stay on two lines.
- Public metadata modules retain static HTTP routes, one shared cover owner, the existing reader/portal size budgets and the offline dependency closure. Chapter summaries retain their editorial attribution.

## Evidence

| Check | Result |
| --- | --- |
| Full host suite before the platform-harness follow-up, with hosted-platform availability mode and no simultaneous build | 5,587 passed; 0 failed; 20 skipped; 5,607 total |
| Native PostgreSQL | Not installed locally; the two native database checks are among the skips and remain required in CI |
| Actual Vale 3.24.0 and textlint 15.8.0 copy lint | PASS; no new T1, no stale debt or allowances; 352 existing debt alerts and 2,305 warnings remain visible |
| Real copy canaries | PASS |
| Browser | Installed Chrome through existing Playwright; Browser plugin unavailable |
| Viewports | English/Japanese × 1440×1000 and 390×844; reduced motion |
| Flows | Homepage first paint, explicit example-language changes, demo tabs, source anchors, English original, keyboard-opened book information, contents through reading settings, settings, genuine Chinese original |
| Browser health | Four cases passed; no page errors or failed static requests; no horizontal document overflow; narrow Japanese heading stays on two lines |
| Platform follow-up | 137 observer/Android/desktop-diagnostic/CJK/typography and actual static Japanese browser checks passed; 12 generated-home HTTP/experience checks passed; no skips |
| Compiled fallback coverage | 65 existing public font assets present; no missing compiled Unicode coverage among the Japanese homepage's 354 Han/Kana characters; this does not establish native Japanese glyph use |
| Public bookshelf | English/Japanese at 390px; keyboard expansion reaches all 64 books; no horizontal overflow; no Chinese editorial text in the English shelf |
| Data/source preservation | Covered by actual reader-instance tests, pure baseline tests and real public-catalog HTTP tests; no model provider configured in the isolated browser server |
| Independent review | Four findings repaired: missing module routes, summary attribution, lost excerpt anchors and focusable links inside decorative figures; final review found no further P0/P1/P2 |

Browser screenshots and detailed execution logs were captured outside the source tree in the task's registered artifact. They contain real public-domain examples and isolated services. Physical devices, assistive speech, actual model dispatch and real-account acceptance were not run.

## Integration failures and recovery

The first broad integration run exposed source/test dependency issues and exceeded the existing eager reader and portal budgets. Presentation data now uses reviewed shared module boundaries; budgets were retained. Extracted-function tests received the actual new pure dependencies rather than removing their assertions.

A later full run passed 5,586 checks but hit one PDF package read while a concurrent build replaced `dist`. Running the build and full suite sequentially produced the passing result above; the failed run is retained in local evidence. One earlier unrelated process-timing failure did not reproduce in its focused check or the final full suite and is recorded as a retry, not a claimed source fix.

The added bookshelf browser probe initially assumed the final batch still had twelve books, then raced scroll-triggered incremental loading. The final probe uses keyboard expansion and waits for actual card counts; all 64 entries render in both languages. This is anonymous public-catalog evidence, not real-account acceptance.

The first platform typography run failed on Linux, Android and Windows. The English homepage now presents an actual Chinese original, so the Newsreader acceptance probe follows the actual English interpretation and separately checks the original's CJK glyph coverage. Its repeated loaded-font observation uses nearest alignment for the already-centered text box; cold scrolling, actual visibility, font evidence, deadlines and scroll tolerances remain enforced. The contract now uses the localized authored page and rejects the wrong Latin font.

Japanese native fonts remain first in all five family tokens; the existing self-hosted CJK family remains the final coverage fallback on hosts without Japanese fonts. That fallback does not establish Japanese-native glyph acceptance. Windows failed before any page observation in an unchanged launcher path; bounded process stderr, spawn and exit facts are now preserved. A later successful attempt alone must not be described as a proven Windows source fix.

The workspace's existing dependency copies were incomplete. Exact locked host dependencies and copy tooling were restored in this isolated worktree. The remaining large public npm archive was assembled from bounded ranges at the same registry and checked against its lockfile SHA512 before an offline installation. Dependency manifests and locks are unchanged.

Linear MCP returned unavailable during lookup and tracking writes. This prevented confirming a new Linear tracking issue; the write failure is retained in the chat and PR. Related language/copy work remains GET-192 and GET-202. GitHub delivery uses the existing authorized local `git`/`gh` login. Merge, public production and local runtime source verification are separate results.
