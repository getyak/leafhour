# Persistent book audio implementation plan

> **For agentic workers:** Use superpowers:subagent-driven-development or superpowers:executing-plans. Independent client work can use superpowers:dispatching-parallel-agents. Track verification below.

**Goal:** One durable book audio edition consumed by iOS and web, with catalog chapter preparation, private first-chapter preparation, early continuous buffering, and version-safe translations.

**Architecture:** Add edition manifests and durable generation jobs above the existing storage abstraction. Stable source-anchored blocks are assets, independent of playback sessions. Public sharing is allowed only for a server-verified catalog original; translation and upload assets remain account scoped. Clients request the same edition API and prefetch before exhaustion.

**Tech Stack:** Existing Node services, durable dataStore CAS/blob, Swift/AVAudioEngine, browser media.

**Spec:** docs/superpowers/specs/2026-11-09-book-audio-editions-design.md; user approved implementation on 2026-11-10.

## Global Constraints
- Preserve AGPL public repository and existing authorization/source/cancellation boundaries.
- Never auto-translate a book for audio. Original, literal, interpretive and each target language are separate assets. Missing translations remain missing.
- Immutable identity covers source version, actual spoken text hash, layer, language, model/voice/output/config and segmentation version.
- Public sharing uses a trusted catalog loader and original only. Private overlays never enter a shared edition.
- No automatic top-ups, new paid subscriptions, new tokens or new deployment chains. Existing production workflow only.
- User explicitly authorized five catalog opening chapters, private first chapters, and playback lookahead. Other catalog chapters are produced on demand, not an unsolicited whole-catalog job.
- Client prepared work is cancelled on pause/navigation/account change, independent import chapter jobs continue. Unknown provider submissions must not be silently retried.

## Shared API
Base `/api/library/books/:bookId/audio/editions`.
- POST `/prepare`: `{contentVersion, chapterId, variant:"original"|"literal"|"interpretive", targetLanguage?, from?:{passageId,start}, scope:"window"|"chapter", throughPassageId?, idempotencyKey}`. Standard edition uses independently configured book narration provider, preferring Eleven v4, never silently substituting the real-time model.
- Response: `{id,editionId,bookId,contentVersion,status,clips,continuation}`. `id` is an authorized job ID. `clips` contain stable `{id,chapterId,passageId,start,end,text,sourceHash,textRepresentation,status,mimeType?,bytes?,sha256?,durationSeconds?}`. Ranges are in canonical spoken plain text. `continuation` is null or `{chapterId,passageId,start}`. A window may snap to the start of the containing stable block; clients must expose real block anchors and must not pretend word alignment.
- GET `/jobs/:id`: same response, resumes only the previously authorized job, no scope expansion. An optional read-only receipt reconciliation is durably throttled and never silently resubmits unknown work.
- POST `/jobs/:id/cancel`: cancels this subscription/job, preserves completed assets; public shared work must not cancel another subscriber. `/requests/:idempotencyKey/cancel` retains a durable tombstone when a creation response was lost.
- GET `/:editionId/clips/:clipId`: authenticated, book/source/layer authorization checked before bytes, sha256 checked.
- GET `/:editionId`: manifest/status, no new generation.
- Capabilities adds `bookAudio:{available,generationAvailable,model,voice}`; ready authorized audio can remain available while new generation is disabled. Old clients remain supported by old routes.

## Review Focus
- Same catalog original across accounts reuses blobs; a private book with the same text cannot probe or reuse private uploads.
- Source or translation edits during generation never publish stale audio; target language and both translation variants never collide.
- Reentrant jobs, cancellation and process interruption cannot double-submit an unknown paid request.
- Playback starts downloading/preparing the successor before current audio finishes, observes speed, and crosses chapters without depending on current-batch end.
- Import completion enqueues a first-chapter job without blocking readable text; durable wake continues after the import request ends.

### Task 1: Edition assets and generation jobs
**Files:** new server/book-audio-*.mjs and tests/book-audio-*.test.mjs; server/audio-routes.mjs and capability integration.
**Produces:** createBookAudioService with prepare/getJob/cancelJob/getManifest/getClip/tick; trusted getCatalogBook injected separately from getBook. Existing storage read/mutate/blob/putBlob abstraction.
- [x] Write failing tests covering durable reuse, two accounts, private isolation, stale translations, exact ranges, concurrency and unknown state.
- [x] Implement stable manifests, v4 HTTP provider, duration/checksum metadata and bounded durable jobs.
- [x] Wire API and verify service/provider/routes.

### Task 2: Web continuous playback
**Files:** app reader audio modules and focused tests.
**Consumes:** Shared API above; capability is the rollout gate.
- [x] Test prepare/download of successor while current clip plays, pause/stop/account invalidation and cross-chapter transitions.
- [x] Use persistent editions for reading, preserve old dialogue/selection fallback as applicable.
- [x] Prefetch by remaining seconds/speed, reuse downloaded bytes, promote ready work instead of creating on ended.
- [x] Verify browser and existing audio tests.

### Task 3: iOS shared editions and continuous playback
**Files:** LeafhourCore book audio client/cache, ReaderSpeech/ReaderNaturalSpeechPlayer, focused Swift tests.
**Consumes:** Shared API above; capability gate; source text/range metadata must be validated.
- [x] Test client identity/range/hash verification, cache reuse and pending successor adoption.
- [x] Use same standard edition for default cloud narration; keep explicit system/legacy voices available.
- [x] Persist downloaded assets in account-scoped storage; no deinit deletion of saved edition assets.
- [x] Prefetch successor before current window ends, cancel playback lookahead without deleting assets.
- [x] Swift build/tests and simulator QA.

### Task 4: Import preparation, first five catalog chapters and translation audit
**Files:** library/portal/import integration; catalog preflight/generation CLI; docs verification.
- [x] Test readable import succeeds even when audio fails; enqueue once; background worker/wake continues job independently.
- [x] Add bounded CLI preflight with trusted catalog order and explicit generate action; reuse stored objects and stop on unknown.
- [ ] Run first-five original chapter generation using configured existing provider/storage and test account after verifying identity.
- [ ] Record exact source/model/config, completed blocks/duration/checksums and repeat playback generation delta.
- [ ] Verify translation persistence/language scoping and document incomplete results separately.

### Task 5: Review, delivery and release verification
- [ ] Review complete diff independently, resolve consequential findings, run affected tests/build plus required CI.
- [ ] Submit one reviewed PR, wait for current checks, merge normally and update main.
- [ ] Track existing production publishing; verify new web API/assets only once actually live.
- [ ] For a formal iOS release advance semantic version and reserve integer build via existing release tooling; distinguish simulator, TestFlight and App Store.

## Execution record
2026-11-10: created isolated worktree from origin/main 117b26aa; original directory and unrelated local artifacts preserved. User approval of existing design covers implementation; no repeat approval gate.


2026-11-10 local implementation/verification handoff:
- Tasks 1–3 are implemented and locally verified; checked items do not mean production or physical-device acceptance. The final combined backend security/audio/legacy-backup/HTTP regression passed 138 tests after the translated-audio availability correction. The root combined audio scope passed 386 tests; hosted adapter scope passed 34. These overlapping focused counts do not establish the full repository/current-CI gate.
- Native final code passed 488 Core tests (2 user-fixture skips) and 93 affected simulator tests (3 actual-provider-sample skips), zero failures. Standard narration now retains a measured multiwindow queue (120-second refill, approximately 180-second target, rate-aware, source-bounded), adopts existing requests across chapters, and uses fixed per-passage CommonMark independent of parallel display. Raw Markdown display receives paragraph-only highlighting.
- Web review regressions passed 38 tests; the completed all-audio web scope passed 344, no failures/skips. Browser evidence used synthetic media; it does not establish production or acoustic gap targets.
- Audio-only export/validate/restore/purge and explicit includeAudio library portability are implemented. Default content backup excludes audio. Private restore cannot publish shared catalog assets or confer provider-history authority; purge remains pending until outstanding private publications are resolved. Final regression results and limitations are documented in [verification](../../verification/2026-11-10-book-audio/README.md).
- The coordinator reports Alice 31/31, Flatland 9/9, and Frankenstein 13/13 opening blocks ready. Meditations continues after receipt recovery and Walden continues. The five-opening plan totals 279 blocks / 183,748 source characters; these are not completed-block counts or a global bestseller ranking. All-five completion, final durations/checksums/configuration inventory and real replay generation deltas remain unchecked.
- Last trusted Apple receipt is 0.3.2 (125); release metadata declares minor 0.4.0. A new numbered build, upload, TestFlight/App Store result, PR/merge and production acceptance remain unverified. Task 5 is intentionally unchecked.

2026-11-10 additional actual-audio opt-in: one new, explicitly Eleven v4 test used LEAFHOUR_BOOK_AUDIO_SAMPLES with an already-saved Walden original MP3/receipt. Model/hash/decoded-duration checks and real native output, pause/resume, 4x completion and duplicate-buffer rejection passed (1 executed, 0 failed/skipped; 13.176 seconds). No provider call or generation occurred during this test; existing Qwen/Turbo tests retain their separate opt-in and prior skips. The formal Apple/production gates remain unchanged.

2026-11-10 final integration: synchronized main through d10f8ef7, retaining the incoming 0.3.3 patch. The feature declares 0.4.0/minor with predecessor 0.3.3; Apple receipt verification remains mandatory before upload. Full local verification passed 5,532 tests, zero failures, one Linux-only skip, before the independently reviewed explicit-retry addition. The later provider/retry delta passed 64 focused tests. Four catalog openings are generated and fully audited with zero-generation replays. Walden is 58/199 ready and externally blocked by ElevenLabs quota_exceeded; the user-approved single-block retry was also quota-rejected. Existing hosted wake predicates were applied transactionally and read back, with the original single cron retained. Production application publication and the remaining data preparation are not complete.

Release baseline follow-up: the intervening 0.3.3 source declaration did not reach Apple; its superseded main CI was cancelled and its release skipped. The 0.4.0 predecessor is corrected to the last trusted 0.3.2, preserving all existing Apple and build-number gates. The metadata-only correction passed 150 release/prepare tests and independent read-only review.

Delivery checkpoint: implementation PR #384 is merged at 76a00125; full main CI 42756120967 and the original PR CI ultimately passed. That initial merge preceded CI completion (auto-merge did not wait), and was not described as prior verification. The reviewed baseline correction PR #385 passed before merge at 61af8735. Duplicate PR #386 was closed/cancelled, preserving its work and excluding it from passed checks. Four full MP3 chapters plus a checksum manifest were exported from saved audio with zero new generation, joined without re-encoding and archive-tested. Walden remains externally quota-blocked. Public application and Apple publication remain separate pending acceptance steps.
