# GET-486 cloud narration and production follow-up

The user requested the remaining blockers be resolved, Web/API published, Chinese and Japanese cloud audio tested, and all six language/platform journeys refined toward 95/100. The user subsequently authorized other configured models while ElevenLabs credits are insufficient. This permits bounded verification with the existing services; no recharge, subscription, new credential or automatic provider substitution was performed.

## First production publication

Source `ab5306be8389dcf1f0211350db001df365df2f56`, main CI [42907924108](https://github.com/getyak/leafhour/actions/runs/42907924108), was published to the original Leafhour Vercel team/project. Deployment `dpl_BkJm1cbMrgQpZ8tmHE85SZtmbZL4` reached READY, with Production alias assignment and the exact GitHub repository, main ref and source verified. `https://leafhour.com/release.json` returned that source; anonymous session remained anonymous and the newly available privacy API returned 401 rather than the older generic 404.

The local Web/API/Agent release was independently activated at the same source. The execution gate is open, queue/inflight/reconciliation counts are zero, and the Agent startup error was cleared by a controlled restart after the candidate API was healthy. The prior immutable release remains recoverable.

GET-314 remains disabled. A single explicitly authorized publication held the original publisher lock. Its intent was fsynced outside the temporary directory before submission. The existing CLI normally retries POST; a reviewed process-local guard disabled retry, redirect and authentication resend, with a lower send counter. Seven controlled tests passed. The original database/witness file identities and bytes are unchanged. Full visible deployment inventory changed from 8 to 9 by exactly this one READY receipt, with old records unchanged and no active request. This is not hourly-publisher enablement or its two-window acceptance.

Production HTTP verification preserves the first failures: the initial 15-second request deadline and a subsequent 30-second run timed out reading the large Don Quixote response. An isolated bounded read completed the 2,906,534-byte JSON body in 15.781 seconds. All earlier catalog iterations had completed their content checks; a 60-second bounded continuation from that edition completed the remaining catalog and final access-boundary checks. Together the sequential runs cover all 64 public editions. The changed deadline is a verification setting, not a claimed production performance fix. A temporary URL-logging wrapper also needed correction to accept URL objects; that harness failure is separate from product results.

## Deductions and fixes

| Detail below target | Cause | Change |
| --- | --- | --- |
| Web cannot choose another configured source voice | Ordinary narration and Gemini role preferences shared an older selector | Explicit MiniMax/Qwen choices use an independent account-local preference and only source-bound selection or prepared narration parts. Dialogue, AI-response preview, role preferences and backups retain their Gemini contract. |
| Reloaded voice summary can name the wrong provider | Eager metadata and the lazy player resolved different preferences | Both now use the same read-only preference, provider-name and language helpers. Missing/unsupported choices display unavailable and do not silently switch services. |
| Qwen returns audio but narration fails format validation | A completed HTTP WAV retains RIFF `0x7fffffbf` and data `0x7fffff9b` streaming placeholders | Only that exact Qwen pair is finalized after complete HTTP, canonical PCM, frame, length, cancellation and 4 MB checks. Two length fields change; PCM bytes remain identical. Other formats/providers retain strict validation. |
| Japanese/English iOS shows fixed Chinese provider errors | Raw service details reached both listening surfaces | An exact allowlist renders declared interface copy in the current language at display time. Raw receipts, unknown text, placeholders, source position, voice, speed and pause state remain unchanged. |
| The contents locator misses taps near its vertical edges | The custom image button reports 44 points but its vertical edge taps miss | Use the same native title/system-image, icon-only and outer 44-point control pattern as the close button. Both outer-only and label-shape attempts still missed real upper/lower taps while center taps worked; those failures are retained. The close button's top edge closed only the contents, preserving the reader, as a same-screen positive control. Post-build edge acceptance is recorded separately. |

The Qwen diagnosis used one bounded 28-character public-source request with the existing project credential. Generation and download both returned 200. The 268,844-byte file contains 268,800 bytes of mono 24 kHz, 16-bit PCM. Offline replay through the repaired full provider passed strict validation with no network calls and unchanged PCM; the generated recording is runtime evidence outside this repository.

## Actual journey evidence and remaining acceptance

| Journey | Chapter evidence | Cloud playback evidence in this follow-up |
| --- | --- | --- |
| Chinese Web | All 16 Analects opening passages visited | Gemini `gemini-3.8-flash-tts` / Sulafat produced 10 ready clips and played across clips at 1.25×. Final candidate UI/provider recovery remains to be checked after its publication. |
| Japanese Web | All five opening chapter passages of the designated Aozora test edition visited at 390 px; no horizontal overflow | Seven Gemini clips ready; actual readyState 4 playback, pause stability, advancing resume and 1.25× verified. Reload retained the paused second-clip checkpoint and did not autoplay or show another modal. |
| English Web | Earlier complete 31-passage Alice chapter evidence retained | Earlier cached cloud playback retained; final follow-up revision still needs its fresh check. |
| Chinese iOS | Prior complete opening chapter evidence retained | MiniMax produced audio and advanced several source hashes, then later requests timed out. Qwen reached the now-diagnosed container error. These partial results are not scored as a passing uninterrupted cloud journey. |
| Japanese iOS | Restored designated edition downloaded; interface and consent flow checked | Only speech permission was enabled through the normal localized privacy screen. MiniMax then timed out without output; Qwen awaits the matching API repair. |
| English iOS | Prior complete Alice chapter evidence retained | Language switch and relaunch retained the source hash, 1.25× and pause state; final repaired cloud journey remains to be checked. |

The Japanese temporary edition contains public Aozora text, is explicitly a QA resource, and was restored through the designated account's normal revision-checked library service. Account identity was checked before operations. It must be recoverably removed after final acceptance; unrelated books and notes are preserved. Reading AI and transcription permission were not enabled for these audio checks.

Six 95/100 passes are not claimed at this source stage. Final deployed playback receipts, CI/merge, native Simulator and Apple upload/processing are recorded separately on [GET-486](https://linear.app/getyak/issue/GET-486). Simulator interaction is not physical-device installation or a native-speaker listening study.

## Source verification

- Source-voice integration: initial RED cases, then 297 affected checks passed. The cold-summary fix subsequently passed 259 affected checks, including ten focused cold cases. These groups overlap and are not added into an invented unique total.
- Qwen repair: two targeted failures reproduced, then 23 targeted and 67 affected checks passed; actual generated file replay was offline and retained the original PCM.
- Native error presentation: 37 failed assertions reproduced before implementation; six focused Core tests passed. The App observation/pause regression passed on Simulator. Its first run failed a fixture assumption that `start` would adopt a seeded nonzero reading anchor; the fixture now establishes a real word callback on the current utterance, preserves the nonzero-offset assertion and checks the saved pause position. This was not a production-code workaround. The failed and passing result bundles are retained separately.
- All 116 affected iOS release/package/change-policy checks passed. The newly signed Simulator app and actual cloud playback are separate acceptance steps.
- iOS release declaration is 0.6.1, previous 0.6.0, patch, based on Apple-confirmed 0.6.0 (147), source ab5306be, upload COMPLETE / processing VALID. The existing workflow allocates the next integer build.
- Independent reviews found and closed the cold-summary defect; the final Web/provider/native review reported no remaining P0/P1/P2 in these changes.
- Copy renewal adds exactly 16 decisions for four keys across four locales. The 311 base records, 420 preceding revisions, 60 historical unknown decisions and 19 structural unknown decisions remain intact. `audio.empty` was excluded from this follow-up after confirming it was an older saved-list uncertainty. Exact evidence is in [source-narration-copy-decisions.json](source-narration-copy-decisions.json).
- The copy ledger's 40 focused checks and eleven real CLI canaries passed. Pinned Vale 3.24.0 / textlint 15.8.0 report zero new T1, stale bindings or exceptions; 352 existing debt alerts and 2,308 warnings remain visible.
- Integration with the separately reviewed consent-dialog repair from PR #398 preserves all 420 earlier revisions, its six independent revisions and this follow-up's sixteen, for 442 total. Both decision files retain their exact original records. The merged ledger passed 41 checks, inventory/lint contracts passed 42, and eleven real CLI canaries passed. All 296 affected audio, dialogue and release checks passed after the merge.
- The native system-button locator then passed all four real edge taps within its outer 44-point target in the thirteen-chapter Alice scene. Each tap moved the current chapter row from y=212 to y=423.33. Its visual accessibility frame is 36 points; the actual interaction check, rather than that frame alone, establishes the expanded target. The outer-only and label-shape failures remain separate evidence. Signed builds passed; final native CI and cloud acceptance still follow the committed source.

Credentials, account identifiers, private library contents, browser authentication state, generated audio and raw native screenshots remain outside the public repository. No model response is presented as a user's note or real reading comprehension.

## Hosted-build failure after the source merge

PR #397 merged as `66b61233c78faae2dc5241c623a9c7856adfa6b9`; its newest main CI [42951434806](https://github.com/getyak/leafhour/actions/runs/42951434806) passed all six jobs. The local Web/API/Agent cutover passed fresh exact-source health checks. The independent Apple release [42954912035](https://github.com/getyak/leafhour/actions/runs/42954912035) produced 0.6.1 (149), upload COMPLETE and processing VALID. A read-only exact-build audit reported internal IN_BETA_TESTING; physical installation and individual tester availability remain unverified.

Production deployment `dpl_32K5r594MjqE5cnFWeM9zSsvJgYT` then reached ERROR because one hosted test failed. The previous healthy production source remained live. The failed request is terminal and closed; it was not resubmitted, and the original publisher database/witness identities and bytes are unchanged.

The failure was `assert.ok(poll)` in the generating-window pause/resume Web test. A fixed number of event-loop turns did not establish that resumed preparation had completed. A controlled, still-pending response reproduces that exact assertion failure locally. The repaired test controls durable cancellation and resumed preparation separately: it checks that cancellation must finish before another prepare request, that both pending phases remain silent, that polling starts only after the real response, and that the saved clip subsequently plays with exactly two preparation requests. All 47 tests in the affected file pass. No production playback code, provider choice, iOS code or release identity changes in this test repair. Fresh CI, a subsequent eligible production publication and six final cloud journeys remain separate acceptance steps.
