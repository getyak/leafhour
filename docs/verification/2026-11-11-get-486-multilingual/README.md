# Chinese, Japanese and English reading and listening

GET-486 uses three language profiles on Web and iOS. These are agent-operated product journeys, not three human participants or a native-speaker study. The requested 95/100 threshold is an acceptance target; an unplayed, blocked or unverified journey does not receive a passing score.

The journey covers the existing account, shelf/search/import, a complete first chapter, listening, pause/resume, settings, language switching and return continuity. A passing journey must retain source text and ownership, provide usable controls in its selected language, complete reading and actual playback, and survive the relevant recovery checks. A blocking operation, wrong source language or frozen interface prevents acceptance. Visual polish alone cannot compensate for it.

## Real content and execution boundaries

- Chinese: The Analects, first chapter, 16 passages.
- English: Alice's Adventures in Wonderland, Down the Rabbit-Hole, 31 Web passages; native chapter text was traversed from 0% to 100% in 18 observed page positions.
- Japanese: Akutagawa Ryunosuke's The Spider's Thread, chapter one, a heading and four source paragraphs. The existing test shelf contained no Japanese original. The task packaged the actual [Aozora text](https://www.aozora.gr.jp/cards/000879/files/92_14545.html) as a temporary EPUB, preserving text and attributing its source. This is a QA package, not a publisher-provided EPUB. After the journey, the exact temporary resource was moved to the trash using its normal book menu. A fresh authenticated trash readback confirmed recoverable removal; the local source/EPUB provenance remains available.

All persistent acceptance resources use the configured test account. Credentials, cookies, account identifiers and raw private shelf data are excluded from this report. Account identity was checked through the service and the native QA entry point.

Public Web baseline was source `609fa7953b99c2430ef6cfffff1a572b85a4377f`. The implementation branch started at `3118c4662e801f15703b03a89cea3a206a00f606`. Patched frontend checks use local worktree assets and, where explicitly stated, the existing live account API through browser request overrides. The final override pass used a separate task browser context with service workers blocked; the older public worker otherwise retained public-release modules despite request overrides. The final loaded guide function was checked for the new cache-version guard. This setup does not test a deployed service-worker update. This is local frontend acceptance, not a production deployment. The unauthenticated loopback capability response did not offer cloud speech. That response is not used to establish the provider configuration or availability of the authenticated public service.

## Deductions and changes

| Observed deduction | Cause | Implemented correction | Evidence and remaining condition |
| --- | --- | --- | --- |
| Japanese/English native users encountered Chinese controls throughout core journeys. | Product-owned strings lacked interface-language resources. | Separate supported interface language, three resource sets, typed interpolation, localized reading/listening/account/shelf controls and system listening surfaces. | Foundation/resource tests and native interaction; original text, custom metadata, notes and translation settings remain independent. |
| Switching language left UIKit navigation titles stale. | The representable depended on hidden defaults and did not update its accessibility label explicitly. | Pass the resolved language into the retained pager and update each existing tab item in place. | A real UIKit hosting regression checks controller/item/selection identity and translated titles. |
| Public-book search and identity remained Chinese in other interfaces. | Stored catalogue metadata was also used as the display label. | Verified public-edition display projections and search aliases; exact source and metadata baselines are required. | Private/custom titles, unknown or changed editions and stored/exported data are not rewritten. |
| English contents showed "1 chapters" for an ordinal. | A generic count unit was reused as a chapter number. | Separate chapter/page ordinals from quantity labels. | Fixed examples cover English/Japanese ordinals and PDF pages. |
| PDF numeric search could return page 113 for query 13. | Localized-title substring matches were unioned with the exact numeric index. | Retain the exact numeric PDF lookup before applying localized-title aliases. | Actual panel matching regression uses 113 pages and invalid numeric queries. |
| An automatic AI guide opened a consent dialog over reading settings. | Background calls reused interactive permission prompting. | Background calls decline prompting; a localized in-place status exposes an explicit action. Stale/missing policy revisions remain unconfirmed. | Mounted tests retain draft, anchor and focus. A browser 428 fixture left only settings open, focused on its reading tab. |
| Newly queued cloud audio remained at generic preparation and polled too early. | The Web player ignored the server's future retryAt. | Cancel-safe deadline-aware polling, a localized queued status, and continued playback of available clips. | Fake clocks, mounted controls and real-provider waiting are recorded separately. Provider capacity has not been changed. |
| Japanese original content was sent to audio as Chinese. | The server's source heuristic only distinguished Han from Latin. | Detect Hiragana/Katakana before Han; normal private-book lists use already-loaded text to correct stale language metadata. | Real ZIP EPUB import→book/view/list→audio manifest regression passes and preserves text/version/IDs/disk bytes. metadataOnly retains its existing fast snapshot; pure-Han ambiguous text is not claimed to be detected as Japanese. |
| An English guide reused a Chinese AI draft from an old cache. | Output was checked for shape but not obvious language mismatch. | Explicit output-language instructions and a conservative mismatch check; legacy client caches receive a read-only server check. | Correct old caches do not generate again. Wrong-language drafts remain preserved; explicit retry creates a new ID and archives old references. Unknown outcomes are never replayed. This is not a native-speaker quality classifier. |
| English native listening could freeze after chapter navigation. | The measurement path repeatedly edited TextKit and recreated accessibility actions, causing layout invalidation. | Separate measurement from presentation and avoid repeated paint/action/height mutations for unchanged input. | Before-fix main-thread sampling captured the stall; repeated-update and selection regressions accompany same-path runtime recheck. |

## Recorded checks

- Full host suite before the final small source-language, strict-guide and native interaction refinements: 5,652 pass, 0 fail, 20 skip. Four skips require native PostgreSQL, copy-tool-dependent cases were separately exercised with pinned CLIs, and other conditional checks remain explicitly skipped. These skips are not acceptance evidence.
- Source-language/import/library/audio affected suite: 79/79 pass, with red cases recorded before each correction.
- Latest consent API/conversation/guide suite: 38/38 pass, including absent/stale revision refusal and legitimate explicit recovery.
- Native Core language/public-presentation suite: 13/13 pass. After the observed audio fallback message was localized, the audio-edition/language Core suite passed 12/12 and the resource checks passed 5/5. An initial unstable test encoding was corrected to use sorted JSON keys; the retry is not reported as an initial pass.
- Native language/listening/artwork/activity tests before the final interaction refinements: 21/21 pass. The final selected native suite passed 39/39, including the real UIKit hot-switch, actual PDF panel matching, no-repeat TextKit mutations, selection preservation and language-changing accessibility actions. The later interaction suite first exposed two old assertions that assumed a Chinese host locale; that test now explicitly selects Chinese and restores the previous preference. A compilation failure from a UIKit property-name collision was corrected before rebuilding. Neither retry is described as a first-pass success.
- The copy lint/canary details and preserved review debt are in the [Web contract supplement](../2026-11-11-get-486-web-consent-audio/README.md). Agent review does not replace a native-speaker editorial review.

## Journey observations

The baseline public English Web player produced actual audio across clips. Pause/resume and 1.25x speed were read back from the media element. Chinese and Japanese new cloud audio reached a server retryAt deadline. A subsequent existing-provider job returned clip error `insufficient_credits`; the provider adapter maps this to a rejected ElevenLabs request, not an account reading-point deduction. No provider switch or capacity expansion was used to conceal this state.

Native Japanese playback was explicitly switched to the installed Kyoko system voice after cloud preparation remained pending. Its real output callback advanced through the Japanese text over more than 30 seconds, including a final-build 33-second run from the first to the second source paragraph. This is system-voice evidence, not a successful cloud-generation result or physical-device listening assessment.

The new native build produced more than 53 seconds of Chinese system-voice output, progressing to passage six. It also produced more than 42 seconds of English system-voice output, progressing through source paragraphs. Its listening screen remained operable on the route that previously froze. Pausing it and switching to Japanese updated the existing shelf tabs and mini-player display labels while retaining the paused book.

All three patched Web narrow-screen profiles used a 390×844 viewport. They traversed respectively 16, 5 and 31 chapter passages. The reader and settings dialog had no horizontal overflow, and no unsolicited dialog was open. The Japanese resource was loaded through the verified live test-account API; this check does not establish that the backend source-language fix has deployed.

## Six-journey readback

| Profile | Complete chapter | Listening evidence | Remaining limit |
| --- | --- | --- | --- |
| Chinese Web | 16 passages; desktop and final 390px frontend | New cloud clips reached provider rejection | No successful new Chinese cloud audio; no 95-point sign-off |
| Japanese Web | Heading and four original paragraphs; final 390px frontend | New cloud clips reached provider rejection | No successful new Japanese cloud audio; no 95-point sign-off |
| English Web | 31 passages; desktop and final 390px frontend | Real public-release cache crossed clips; pause/resume and 1.25x read back | New clip preparation also hit provider credit rejection |
| Chinese iOS | First chapter traversed to 100% | System output advanced to passage six over 53.55 seconds | Physical-device sound and new cloud generation remain separate |
| Japanese iOS | First chapter traversed to 100% | Installed system output advanced to the second paragraph over 33.05 seconds | Physical-device sound and new cloud generation remain separate |
| English iOS | Chapter traversed from 0% to 100% | System output advanced across paragraphs over 42.58 seconds | Physical-device sound and new cloud generation remain separate |

A real empty composer was filled with a temporary multilingual unsent draft, switched from Chinese to Japanese through the retained root pages, and read back intact. The temporary draft was cleared without sending a message. Initial interface-language selection was restored to System. A cold System-language probe observed Japanese and Chinese root tabs; its first English probe ran before the root was ready and was not counted as passing.

## Release and completion

The iOS capability is declared as minor version 0.6.0, following the trusted Apple 0.5.0 (141) VALID/COMPLETE receipt. The workflow reserves build numbers independently. The final local Simulator build, including the localized core audio fallback, completed successfully. Source merge, Simulator acceptance, TestFlight processing, released installation and physical-device audio remain separate evidence states.

Production Web publishing must use the existing protected production chain. The observed hourly entry was disabled; this task does not enable it, push production directly, create a second deployment chain or treat a queue-only workflow as a release. GET-486 remains open until required acceptance is complete. No blanket claim that all six released journeys exceed 95 is made while an applicable blocking or unverified state remains.

## CI follow-up

The first PR run found a test-lane integration failure: the new native catalogue consistency test imported the runtime EPUB parser, while the offline iOS release-contract job deliberately installs no Node dependencies. The test was moved to the normal dependency-installed Web suite as `tests/native-public-book-presentation.test.mjs`; it was not skipped. Changes to its cross-platform generator explicitly select both Web and native/release checks.

The corrected local selection passed 324 Node tests and 326 Python tests. The offline release Node group was also executed with this worktree's owned `node_modules` temporarily absent: 317/317 passed, and the directory was restored in a finally block. The actual catalogue consistency test passed in its dependency-installed lane. These results do not replace the latest PR CI gate.

Both client caches now require the language-check version before showing a saved guide. Legacy caches are rechecked read-only; a missing remote row does not authorize automatic replacement. Native retry intent retains the original guide. The old public API does not return this marker, so matching guide-service publication is required before this feature can be accepted on the released service; unmarked results stay unconfirmed. The Core guide suite passed 7/7 after this final compatibility change.

The expanded native guide run exposed a test that paired account B with account A's local library but expected account B's privacy request to continue. Production correctly refused this scope. The test now asserts that refusal and separately constructs account B's own isolated library before checking its independent consent. No account guard was relaxed.

A second expanded guide run exposed a test-only concurrent-writer race: it kept editing a retired draft controller after another controller had opened the same file. The fixture now writes through the active controller, flushes it, and hands over to the cold/restored controller. Independent source review confirmed that production ordinary chat and reading pages share the same owner/book controller; translation workers do not enable this draft store, and contents search uses a separate namespace. The original voice/history assertions remain. The storage layer itself is not claimed to merge arbitrary concurrent controller instances.

After those fixture corrections, the expanded 45-test native selection ran three times to check the observed lifecycle race: **135 executions, 0 failures**. The selection includes guide cache/consent/reference recovery, unsent voice preservation, language changes, exact PDF matching, native listening output controls, artwork, selection and stable repeated text layout. The earlier failures remain recorded above.
