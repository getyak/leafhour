# Persistent book audio — implementation and verification

Date: 2026-11-10. Status: implemented and locally verified; the authorized five-book preparation and delivery/release gates remain open. This record does not establish production deployment, TestFlight distribution, physical-device acceptance, or a completed five-book batch.

Design: [approved book audio design](../../superpowers/specs/2026-11-09-book-audio-editions-design.md). Execution: [implementation plan](../../superpowers/plans/2026-11-10-book-audio.md).

## Verified behavior

### Editions, source boundaries, and reuse

The standard book narration path is independent of realtime conversation speech. `natural-auto` uses the durable edition when `bookAudio.available` permits it; explicit legacy provider voices and system speech remain available. Standard preparation does not silently fall back to a realtime model.

Stable assets bind the authorized source, actual spoken text, UTF-16 block range, layer, language, segmentation, model, voice, output, and configuration. Current segmentation is `source-plain-fixed-1200-v3`. TXT/PDF/EPUB/structured originals retain their exact stored text. Markdown originals (`md`, `markdown`, `text/markdown`) use fixed CommonMark plain text. Translations retain their exact stored text. Original, literal, interpretive, and each target language remain separate; missing translations are not generated or filled with original speech.

Cross-account reuse requires an exact match against the separate trusted catalog loader and its explicit audio permission. Private uploads, overlays, translations, and untrusted restored recordings remain account scoped. A copied text hash alone grants no access. Checksums, MIME, byte counts, current source authorization, and canonical ranges are checked before audio delivery/playback.

Deterministic tests cover shared-original reuse, private isolation, changed translations, unchanged earlier blocks after a later edit, concurrency, cancellation, and unknown paid submissions. These fixture results are separate from the still-pending real second-account/replay generation-delta measurement.

### Continuous playback and cancellation

Web and iOS prepare successors before current output is exhausted, using real audio duration and playback speed. Standard playback refills below approximately 120 seconds and targets approximately 180 seconds. Targets can overshoot by one already-authorized bounded window, or remain unmet at a source ceiling, end of book, unavailable content, or insufficient generation throughput.

The native player retains multiple validated passage/chapter windows and adopts completed or in-flight requests without replacing their original identity. Its source ceilings are 480 blocks and 32,000 UTF-16 units, with capacity reserved before a new window. Downloaded assets survive playback object teardown. The persistent cache is origin/account/source/layer/language/model/voice scoped and checksummed; logout clears local audio access/copies while retaining unresolved request receipts.

Native timing comes from decoded files and AVAudioPlayerNode samples. A ten-paragraph fixture, two seconds per paragraph with synthetic generation delay, prepared all ten while the first actual PCM file continued playing; requests remained serial. Tests also cover the 180-second target, 2× scaling, source ceilings, cross-chapter adoption, and cancellation of multiple prepared windows plus an in-flight successor.

Pause, stop, navigation, account/source changes, and microphone handoff retire playback lookahead. Independently authorized import-chapter jobs are not cancelled. Unknown submissions retain their original receipts and cannot be silently resubmitted under new keys. Optional read-only history reconciliation is restricted to a previously authorized job with trusted local provenance; ordinary automatic retries are durably throttled to once per 60 seconds.

Standard Markdown audio uses a display-independent per-passage CommonMark path in every view mode. Visual/system Markdown retains GFM behavior. Where the transcript retains raw Markdown, source highlighting stays at paragraph scope; canonical word offsets are not invented or applied to a different display representation.

### Account consent and import preparation

`GET/POST /api/account/book-audio-preferences` stores `autoPrepareFirstChapter` per account, defaulting to false. Web and native voice settings expose the opt-in and explain that first-chapter text is sent to the speech service while the book can already be read. Changing the preference does not itself submit an audio job.

Import admission is durable and idempotent. A permitted first-chapter job is separate from readable-text completion and survives the import request ending. Audio failure does not make the imported text unreadable. Interactive windows have priority over unsent background chapter work. Purge invalidates an outstanding pre-purge import intent rather than letting it recreate private audio on a later wake.

### Export, restore, purge, and unavailable generation

Audio is independently portable through the existing authenticated book routes:

| Operation | Contract |
| --- | --- |
| `GET /api/library/books/:bookId/audio/export` | Preserves legacy fields and adds the durable `bookEditions` envelope. `?audio=0` omits binary audio. Export reads existing assets and never generates missing speech. |
| `POST /api/library/books/:bookId/audio/editions/jobs/:id/retry-unknown` | Requires explicit duplicate-charge acknowledgement, the exact original request/clip, and an immutable confirmation key. Retains the old uncertainty/dispatch audit. This job retries only the confirmed blocks and pauses its ordinary pending tail; independently authorized subscriber jobs retain their original scopes. Replaying or changing the confirmation cannot authorize another attempt. |
| `POST .../audio/validate` | Read-only validation of the complete source/layer/configuration/range/file contract before restore writes. |
| `POST .../audio/import` | Revalidates and restores assets without jobs, TTS requests, or reservations. Untrusted backups restore privately under the receiving account and cannot replace shared catalog audio. |
| `GET /api/library/export` | Default content backup excludes audio, so a long recording does not block export of books or personal reading records. |
| `GET /api/library/export?audio=1` | Explicit `includeAudio: true` library export includes eligible durable audio; restore preflights that envelope with the incoming book. Empty audio is omitted. |
| `POST .../audio/editions/purge` | Removes owned private manifests, asset records, and blobs. Returns completed `purged` only after physical deletion; an outstanding publication remains `purging` (HTTP 202). Shared catalog assets remain intact. |

Restore verifies hashes, real decoded duration, exact canonical blocks, source/layer/language, and configuration before writes. Concurrent publication uses immutable checksum-specific bytes, so a losing restore/provider result cannot overwrite the winning ready asset. Unknown migrated work stays unknown and does not authorize a platform-history probe. Metadata-only backups do not label missing audio bytes ready or schedule generation.

Private deletion uses a durable epoch/tombstone and publication inventory. Late provider or storage results cannot recreate a completed purge. An unresolved publication intent keeps deletion pending for reconciliation; it is not expired merely to claim success. Ordinary recoverable book removal/archive is separate from this destructive purge operation.

The audio-only export/import pair retains its existing 32 MiB total-envelope limit, including both legacy sessions and book editions. Export refuses an oversized combined file before sending it; `?audio=0` remains available for a manifest without binary media. The domain book-edition envelope is bounded at 256 MiB, with individual files at most 4,000,000 bytes, for explicit library backups restored through the existing staged library-archive transport (512 MiB maximum). Content-only library export remains independent of media limits. This is not a claim of an atomic transaction across every library workflow.

Ready authorized audio can be replayed with generation credentials unavailable. `available` and `generationAvailable` are distinct; a saved contiguous prefix can play without pretending the missing tail is prepared. Native downloaded playback also works offline, including while a separate unresolved generation receipt remains fenced. These are deterministic contract tests; no claim of production offline coverage for every book/configuration follows from them.

## Executed verification

Counts below identify separate, overlapping runs; they must not be added together as one test total. Raw runtime/provider data and credentials are not committed. Local evidence filenames identify the retained execution logs.

| Scope | Executed result | Evidence |
| --- | --- | --- |
| Final LeafhourCore suite | 488 tests, 486 executed successfully, 2 skipped, 0 failures | `leafhour-ios-buffer-core-final.log` |
| Affected iOS simulator regression before the additional v4 opt-in, Xcode 26.4 / iOS 26.4 | 93 tests, 90 executed successfully, 3 skipped, 0 failures; test build succeeded | `leafhour-ios-buffer-final.log` |
| Additional true Eleven v4 native playback opt-in | 1 executed, 0 failed/skipped; 13.176 seconds | `leafhour-ios-real-v4-sample.log` |
| Web focused review regressions | 38 passed, 0 failed/skipped | `leafhour-book-audio-web-review-focused-final.log` |
| Web/all-audio regression scope | 344 passed, 0 failed/skipped | `leafhour-book-audio-web-review-all-audio-final.log` |
| Final backend security + audio/legacy-backup/HTTP regression | 138 passed, 0 failed/skipped | `leafhour-book-audio-security-final-tests.log` |
| Root combined audio regression | 386 passed, 0 failed/skipped | `leafhour-book-audio-all-focused.log` |
| Hosted adapter regression | 34 passed, 0 failed/skipped | `leafhour-book-audio-hosted-final.log` |
| Library export/portability regression | 24 passed, 0 failed/skipped | `leafhour-book-audio-library-export-final.log` |
| Latest root integration regression | 6 passed, 0 failed/skipped | `leafhour-book-audio-root-final.log` |
| Local remote-executor/gateway/worker fixture | 1 passed, 0 failed/skipped; synthetic provider | `leafhour-book-audio-executor.log` |

Core skips require an explicitly selected local text sample and local novel directory. Simulator skips require task-owned actual-provider samples: Qwen playback, ElevenLabs Turbo playback, and downloaded-clip pause/resume. They were not replaced by synthetic success claims. Synthetic WAV tests do exercise real native playback, cancellation, rate, and scheduling. Legacy optional sample variable: `LEAFHOUR_NATURAL_AUDIO_SAMPLES`. A separate true v4 sample opt-in uses `LEAFHOUR_BOOK_AUDIO_SAMPLES` and the files `elevenlabs-v4.mp3` / `elevenlabs-v4-receipt.json`; it is not relabelled as Turbo or Qwen. No variable value or access-bearing path is published here.

The separate v4 opt-in was executed using an already-saved public Walden original MP3 and sanitized receipt. The test checked `model == eleven_v4`, SHA-256, and decoded duration against the 23.980408-second receipt; played through real native output; paused with a stable buffered duration; resumed at 4×; and finished two distinct test clip positions without requeuing the first clip. The two-position queue is a controlled fixture using one real recording, not a claim that the source book repeats that paragraph. Only this new test was run for the real sample. It passed without generating speech or contacting a provider; legacy Qwen/Turbo opt-ins remain skipped. This supplements, rather than relabels, the earlier 93-test regression run.

A native integration fixture used real Alice catalog/source/service metadata and synthetic bytes: exact raw 461-unit TXT range, source hash, and long clip/edition identifiers. It proves text/range compatibility, not the identity or quality of a live generated catalog asset.

Browser verification exercised the actual reader audio module and native HTMLAudioElement using an eight-second synthetic WAV. Successor requests/downloads happened while the first clip played, and cross-chapter adoption did not re-fetch prepared assets. Review fixtures also verified stop/restart at clip one; paused metadata-only restoration of a 3.25-second checkpoint; explicit play downloading only the stored clip; and a disabled standard preview issuing zero prepare calls. Browser blobs are a bounded transient cache, not an implemented IndexedDB offline-download manager or cross-device position sync.

Failure-first evidence includes rejected/mismatched source metadata, bad audio checksums, lost submission receipts, the old one-successor limitation, Markdown parallel-mode rejection, and CommonMark/GFM differences. An intermediate native test run had two unused XCTest expectations; after test cleanup, the full affected run passed. The backend security follow-up exposed a translated-audio discovery bug with generation disabled. It was corrected; the final combined audio/legacy-backup/HTTP regression passed 138 tests, zero failures/skips. The earlier 62-test run is not relabelled as the final run.

An earlier repository-wide `npm test` during integration completed 5,388 tests: 5,363 passed, 11 failed, 14 skipped. Reported failures involved the Node 26 SKIP reporter, the then-changing copy-review ledger, permission-mode local-instance networking, symlinked hosted-PDF dependencies, and missing local DSH runtime files. That run does not establish a green final repository gate. Final repository/runtime checks and current CI belong to the delivery gate below.

After using the required Node 22 runtime, a local dependency installation, the pinned copy tools and the completed source/review fixes, `npm run verify:deploy` passed: **5,533 tests, 5,532 passed, zero failed, one Linux-only skip**. The same command built/initialized the isolated reading runtime (934 files), built and checked the public web output, checked the 1,673-file software release allowlist, and checked release provenance. This complete run preceded the subsequent narrowly confirmed unknown-block retry addition; that increment requires its own focused tests/review and the PR's exact-source CI. The missing 0.4.0 release note from an intermediate run was corrected and its release tests passed.

## Authorized catalog preparation snapshot

The coordinator verified the designated test identity before the authorized live preparation. Selection follows the site's versioned catalog order; it is not a worldwide sales ranking. Only the five selected opening chapters are authorized for this batch. Other chapters remain on demand.

The bounded plan contains **279 blocks and 183,748 source characters** (the CLI's UTF-16 source-length sum). At this documentation handoff:

| Book | Confirmed ready blocks | State |
| --- | --- | --- |
| Alice's Adventures in Wonderland | 31 / 31 | Opening chapter ready |
| Flatland | 9 / 9 | Opening chapter ready |
| Frankenstein | 13 / 13 | Opening chapter ready |
| Meditations | 27 / 27 | Opening chapter ready |
| Walden | 58 / 199 | Stopped: provider quota exceeded |

Do not interpret 279 as the number already completed. Final per-book manifest/source/model/voice/configuration, measured duration/checksum inventory, receipt recovery, and replay generation deltas must be recorded after the batch closes. Code defaults (`eleven_v4`, `mp3_44100_128`) alone are not proof of the actual live run's complete configuration. No API keys, session tokens, signed clip URLs, private account identifiers, or user-uploaded books belong in this public record.

The four completed chapters have also passed authenticated download checks for every saved block. The [sanitized audit](catalog-opening-audit.json) records their actual manifest model (`eleven_v4`), voice, content version, edition ID, byte checksum and measured duration. Alice totals 732.500 seconds, Meditations 1,425.162 seconds, Flatland 247.380 seconds and Frankenstein 442.122 seconds. Replaying their saved opening windows through an instance with generation disabled returned ready, with **zero provider-generation calls** in that audit. The separate Walden production task was still running; the zero count refers to these replay checks, not all platform activity.

The later [preparation snapshot](catalog-opening-progress.json) records the external blocker: Walden has **58 / 199** ready blocks, and ElevenLabs started rejecting new requests with HTTP 401 and the exact `quota_exceeded` code. The user explicitly confirmed one 1,127-character uncertain-block retry. Its one new attempt was admitted with a durable confirmation and was also rejected for quota, so it produced no new audio; the previous uncertainty remains in the internal audit. Generation was stopped. No top-up, new subscription, alternate provider or replacement key was used. Existing ready files remain reusable; the five-book data task is incomplete until the configured speech capacity is restored.

The existing hosted `reader_internal.wake_ingestion()` function was extended in a transaction to recognize the book-audio and import-intent queues. Readback confirmed both predicates and exactly one existing recovery cron. No new cron, secret or account was created. The current public application still requires publication of this implementation before that wake can perform the new audio work.

## Delivery and remaining acceptance

- Implementation/local deterministic verification: recorded above.
- Five authorized catalog openings: not yet all complete.
- Final focused integration after the initial retry addition: 656 passed, zero failed/skipped, including pinned copy tools. The final provider/retry/service/routes increment passed 64 tests. Independent review of the final retry/provider changes passed 53 and 24 tests respectively, plus the reported controlled race/error checks. These scoped counts are separate from the earlier complete repository gate and from exact-source PR CI.
- Independent review: [final source review](review.md) closed the reproduced restore/outbox/transport issues and the explicit-retry scope, nonce and old-poll races. The provider quota-classification increment also passed independent review. These are local source/synthetic conclusions.
- Implementation merged in [PR #384](https://github.com/getyak/leafhour/pull/384), main source `76a00125e9c3c9424169690d879efdad3a9d1097`. Its [full main CI](https://github.com/getyak/leafhour/actions/runs/42756120967) passed every selected area, including web/runtime, catalog, native iOS and the final gate. The original PR CI also finished successfully. The first merge happened before those checks completed because auto-merge did not wait as expected; this process error was acknowledged, and the passing results are subsequent evidence, not a claim that checks preceded that merge.
- [PR #385](https://github.com/getyak/leafhour/pull/385) corrected the release predecessor to the last trusted Apple 0.3.2 after its checks passed. Source `61af87350835943ed5bee653eb16927ae61a5940` contains the correction. Duplicate PR #386 was closed and its CI cancelled; cancelled work is not counted as verification. The local main was updated after the implementation merge, preserving unrelated untracked work.
- Production API/assets, durable hosted wake deployment, same-commit live acceptance: not completed by this record.
- Last trusted Apple receipt: **0.3.2 (125)**. The declared next version is **0.4.0**, a **minor** change. The intervening 0.3.3 patch was a source declaration, not an accepted Apple release. Its superseded main CI was cancelled and the release workflow skipped. The follow-up correction declares the last trusted 0.3.2 as predecessor; upload still requires the existing independent Apple baseline check. No new numbered build, TestFlight upload, App Store release, or physical-device result is claimed here.
- Cold/warm first-audible latency, weak-network throughput, 30-minute gap measurements, and physical-device listening quality remain unverified.

## Standalone listening delivery

The four completed opening chapters were exported from their existing authenticated, checksummed assets and joined without re-encoding into MP3 files. FFprobe measured 731.690 seconds (Alice), 1,424.457 seconds (Meditations), 247.144 seconds (Flatland), and 441.783 seconds (Frankenstein). The small difference from summed clip-frame duration comes from the joined MP3 container/frame metadata. A task-owned ZIP with all four files and a checksum/source/model manifest passed archive-integrity validation. These runtime media artifacts are delivered outside Git; no speech was generated during export. Walden was excluded from the complete-chapter package because its chapter remains incomplete.
