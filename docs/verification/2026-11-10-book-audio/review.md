# Book audio final source-code review

Review date: 2026-11-10. Scope: the uncommitted implementation in `/Users/xiongxinwei/.codex/worktrees/book-audio-20261110`, against base `b3dca550`; observations below refer to the source state inspected before the parent applies these findings.

**Final verdict: no remaining blocking issue found in the reviewed core and explicit unknown-retry increment.** All three original P2 findings, the retry increment's initial scope/key findings, and the later old-poll/activation race are closed by the follow-up checks below. Reviewed scope includes the core server's new import/outbox flow, audio restore and private-state merge rules, backup transport boundaries, bounded capture/handoff waiting, and the new explicit unknown retry. This is a local source-code and synthetic-test conclusion, not a production, deployment, real-provider, or physical-device acceptance claim. Findings remain documented for traceability.

## Findings

### [P2] Preserve an active local dispatch when restoring an unknown clip

Location: `server/book-audio-portability.mjs:109` (interacting with `server/book-audio-service.mjs:309-312`).

The unknown-marker restore branch unconditionally replaces every non-ready asset, including an asset currently `generating` with a valid local lease. It changes the status to `unknown`, clears `lease`, replaces the local request identity, and sets `reconciliationAllowed:false`. When the already dispatched local provider returns valid audio, the ready-state CAS refuses it because the status/token no longer match. The audio remains unavailable and cannot be reconciled, although its actual local request succeeded. This is a loss of an accepted paid result caused by restoring metadata without audio bytes.

Reproduction: `/tmp/leafhour-book-audio-final-review-repro.mjs`, first case. A synthetic private clip is held inside `synthesize`; a valid same-source unknown backup is restored; then the provider returns a valid WAV. The existing job remains `unknown` and `getClip` rejects with `audio_not_ready`.

Required correction: make unknown-marker merging preserve active local submission/lease and trusted local recovery state. Add a regression that restores an unknown marker during an active local dispatch and proves that the subsequent valid result remains playable. Ready incoming bytes may follow the separately tested immutable-file winner rules.

### [P2] Persist a repairable first-chapter intent before acknowledging import

Location: `server/library-service.mjs:392-394`; root integration at `server/portal.mjs:106-108`; durable consumer at `server/book-audio-imports.mjs:17-27`.

After the book and shelf entry have been committed, `onBookImported` is the only place that creates the audio import intent, and every callback failure is swallowed. A transient store failure, the explicit 200-job import-queue capacity limit, or process loss after book publication but before the callback commits leaves a successful import with no audio intent and no durable repair marker. The background consumer only scans its existing queue, so a restart never repairs this gap. Explicitly uploading the book again invokes the callback, but that does not satisfy durable automatic first-chapter preparation.

Reproduction: `/tmp/leafhour-book-audio-final-review-repro.mjs`, second case. The callback throws a synthetic queue-persistence failure. Import still acknowledges the readable book, and reopening/reading it does not invoke handoff repair. The existing import regression explicitly repairs this only through manual reimport.

Required correction: preserve the desirable behavior that audio failure does not roll back readable text, while durably recording the intended audio handoff with the import publication (or recording a durable repair marker consumed by a restart-safe repair path). Cover failure before initial queue persistence, rather than only failure transferring an already persisted audio intent into the edition queue.

### [P2] Make audio restore accept backups that the matching export produces

Location: `server/portal.mjs:348`, compared with `server/book-audio-portability.mjs:5,59,63` and `server/audio-routes.mjs:13-26`.

The new book-edition export and domain validator accept up to 256 MiB, and `/audio/export` includes that complete object. Its paired `/audio/validate` and `/audio/import` endpoints still have the legacy 32 MiB request-body cap. A normal larger chapter can therefore be successfully exported as an advertised audio backup and then be impossible to validate or restore through the same HTTP feature, even in a local instance without a hosted platform limit. The existing library staged-restore endpoint does not directly accept the separate audio-backup envelope.

Reproduction: `/tmp/leafhour-book-audio-final-review-size-repro.mjs`. Seven distinct valid 4,000,000-byte synthetic WAV clips produce a 37,340,146-byte audio backup. `exportBook` and `validateBookBackup` both succeed, but the actual portal handler rejects both paired HTTP endpoints with 413 before routing.

Required correction: align export with an available restore transport, preferably a bounded/staged path that also handles hosted request limits. Do not silently raise the domain limit while the only paired restore route remains lower. Add a round trip above the previous 32 MiB boundary.

## Verification and reviewed safeguards

Executed with Node 22.22.0:

```text
node --test tests/book-audio-*.test.mjs tests/library-portability*.test.mjs tests/audio-http.test.mjs tests/audio-backup.test.mjs
169 passed; 0 failed; 0 skipped
```

Log: `/tmp/leafhour-book-audio-final-code-review-tests.log`.

Both standalone reproduction scripts completed successfully using only synthetic fixtures and temporary directories. Neither script edits implementation files, calls a real speech provider, accesses real user data, or uses the internet.

The review independently followed the code rather than accepting the prior security-fix note as evidence. The reviewed implementation requires a trusted catalog grant and current source match for shared originals; keeps translations/uploads owner-scoped; maps all untrusted restored audio into the restoring owner's scope; fences imported unknown requests from provider-history authority; uses immutable checksum-bound candidate files; retains legacy public v3 blob-path reads; inventories private publication paths before writes; and fences purge before collecting deletion inventory. Existing tests cover failed admission/registration, concurrent private restoration/provider delivery, source changes, cancellation, expired leases, owner-bound history receipts, and two-account isolation. Purge deliberately remains pending for unresolved publication intents after process loss; this is a disclosed conservative limitation, not evidence that physical deletion has completed.

The browser and native playback-buffer implementations were outside this assigned source-review slice. Their behavioral acceptance should remain separate from these backend checks.

## Follow-up review of the two backend corrections

The restored-unknown/local-dispatch issue is **closed**. `restoreBook` now preserves an existing generating/unknown asset when the incoming backup has no audio bytes, in both the initial read and the mutation callback. The new tests prove that an in-flight successful local result becomes ready/playable and that an existing local unknown receipt is unchanged by imported metadata.

The missing import-intent issue is **closed**. New private imports capture consent and write a small `_bookAudioImport` marker atomically with the visible shelf row. Handoff failure or a response without the exact `queued:true` and deterministic intent ID leaves the marker pending. A later authorized book open repairs only that book; a shelf list repairs at most two due markers. The retry boundary is durable, and a stalled handoff does not hold readable text indefinitely. The callback has a recursion guard, the marker is omitted from shelf responses, and existing books without a captured marker are not armed by subsequently enabling the preference. Consent capture itself remains conservative: if authorization cannot be captured, the implementation does not invent an armed intent.

Independent follow-up command, Node 22.22.0:

```text
node --test tests/book-audio-import-outbox.test.mjs tests/book-audio-import-intents.test.mjs tests/book-audio-import.test.mjs tests/book-audio-portability.test.mjs tests/book-audio-http.test.mjs tests/book-audio-library-portability.test.mjs tests/library-portability*.test.mjs
74 passed; 0 failed; 0 skipped
```

Log: `/tmp/leafhour-book-audio-final-code-review-recheck.log`. Changed tracked library/test whitespace checks and syntax checks of the import and audio-portability modules passed. No new blocking issue was found in these two backend corrections. The original standalone reproduction script records the pre-fix failures and is not a test oracle for the corrected implementation.

## Follow-up review of HTTP backup capacity and asynchronous sending

The export/restore capacity mismatch is **closed** under the agreed existing audio-only contract. `server/audio-routes.mjs:17` checks the complete combined legacy-plus-book-edition JSON envelope before any response is sent. It rejects an envelope over 32 MiB with 413, while `?audio=0` retains the metadata-only path. The new regression deliberately combines two individually smaller objects into an oversized total and verifies that sending is never started.

All JSON `send` calls in the audio route now await the returned promise. The controlled backpressure fixture confirms that route completion remains pending until the asynchronous sender completes; the root portal already awaits the route handler and its streaming sender. No additional streaming transport was added or inferred.

Independent follow-up command, Node 22.22.0:

```text
node --test tests/book-audio-routes.test.mjs tests/book-audio-portability.test.mjs tests/book-audio-http.test.mjs tests/book-audio-library-portability.test.mjs tests/audio-http.test.mjs tests/audio-backup.test.mjs tests/library-portability*.test.mjs
70 passed; 0 failed; 0 skipped
```

Log: `/tmp/leafhour-book-audio-final-code-review-routes-recheck.log`. Audio-route syntax and tracked whitespace checks passed. The selected tests include default content-library export refusing to read audio and restoration into a text-only instance. No new blocking issue was found in the capacity/await correction.

Verified documentation boundary: `docs/verification/2026-11-10-book-audio/README.md:54` states that **256 MiB is the domain book-edition limit for explicit library backups using the existing 512 MiB staged library-archive restore path; it is not an audio-only HTTP export/import promise**. The audio-only pair retains its 32 MiB total-envelope limit. This review did not execute a maximum-size 512 MiB archive or claim hosted production transfer acceptance.

## Final frozen-source check: bounded capture and handoff waiting

The default waits in `server/library-service.mjs:86,117-146` are one second each. Consent capture and queue handoff each use a bounded promise race with timer cleanup. A capture that times out does not later arm the visible book. A handoff that times out leaves the previously committed pending outbox marker and durable retry boundary intact; the text remains readable. Host scheduling can retain the original handoff in the background, while the deterministic owner/book/source key makes subsequent repairs idempotent. A later source version, current consent checks in the import bridge and worker, and the existing edition-service source checks remain in force; waiting does not lend the handoff another owner's authority or a broader source scope.

Independently ran the complete `tests/book-audio-import-outbox.test.mjs`: **7 passed, 0 failed/skipped**, including the stalled-handoff case. Log: `/tmp/leafhour-book-audio-final-code-review-bounded-wait.log`. Library-service syntax and tracked whitespace checks passed.

Also executed `/tmp/leafhour-book-audio-final-review-late-handoff.mjs`, three additional synthetic controlled cases:

- A first handoff times out; the later authorized open repairs and completes the audio job; the original late handoff then arrives after its queue row was consumed. It reuses the existing deterministic edition job and causes no additional provider generation. A transient repeat handoff is possible after queue consumption, but it does not create a second paid audio job.
- Current consent is disabled while the original handoff is delayed. Its eventual enqueue rechecks that consent and creates no queued work.
- Consent capture resolves eligible only after its bounded wait expired. Later authorized open/list does not arm or enqueue that book.

All three checks passed. They used temporary directories and a synthetic WAV provider, without internet, real user data, real speech services, publication, or deployment. No new blocking issue was found in this final increment. The reviewed result is ready for the parent task's normal commit/PR process; no production outcome is asserted.

## Additional review: explicitly approved unknown retry

This later increment adds `retryUnknown` and its HTTP route. Existing focused tests passed independently: **9 passed, 0 failed/skipped**, log `/tmp/leafhour-book-audio-retry-unknown-review.log`. Two additional controlled reproductions reveal missing cases.

### [P1] Targeted retry continues into ordinary pending chapter clips

Location: `server/book-audio-service.mjs:286-291,360`.

After `finishRetry` removes the approved clip from `retryClipIds`, the loop continues through the job's normal cursor. If the approved unknown clip was at that cursor and later chapter clips are still pending, the worker skips the now-ready target and dispatches those other clips too. A confirmation intended to remake one specific clip therefore causes additional unspecified generation.

Reproduction: `/tmp/leafhour-book-audio-final-review-targeted-retry.mjs`. A chapter starts as `[unknown,pending,pending]`. Only the first clip is explicitly approved. Synthetic provider calls become `One.` (original unknown), `One.` (approved retry), `Two.`, `Three.`. The existing targeted test chooses a later unknown while an earlier unknown still blocks the normal cursor, so it does not cover this expansion.

Required correction: keep targeted-retry processing distinct from normal chapter resumption and stop after the approved retry targets are handled. Preserve the actual aggregate job state without automatically releasing pending tail generation under the one-clip confirmation. Add the original-cursor-unknown plus pending-tail fixture.

### [P2] A confirmation nonce can be reused with another clip target

Location: `server/book-audio-service.mjs:175-190`.

The idempotency lookup is stored only on the selected asset's `unknownRetryApprovals`. Reusing the same key for another unknown clip in the same job does not encounter the first asset's approval, so it is accepted as a fresh approval rather than rejecting the changed target. That fails the requested closed behavior when the same nonce changes clip semantics.

Reproduction: `/tmp/leafhour-book-audio-final-review-retry-key.mjs`. Two clips are already unknown in the same chapter job. The same confirmation key is submitted first for clip 1 and then clip 2, with each clip's previous request ID. Both are accepted and dispatched.

Required correction: durably bind the confirmation nonce in the authenticated job/book scope to the complete intended target semantics, including clip ID and previous request ID, and reject reuse with changed semantics. Keep per-asset audit history and private deletion inventory intact.

The inspected increment otherwise retains the prior dispatch documents and appends the previous request/provider receipt/timestamp to an internal audit; strips this audit from manifest/export responses; requires explicit duplicate-charge acknowledgement; checks owner, current source, configuration and unknown state; and uses the existing private publication fence. No real speech call was performed during this review. The actual requested live retry should wait for the two gaps to be resolved or be constrained by separately reviewed exact scope, rather than treating the nine passing tests as proof of those missing cases.

### Follow-up of the targeted retry and nonce corrections

Both initial retry findings are closed in the subsequent implementation. `retryOnly` is durable on the approved job, and the runnable guard is used by registration, reads, worker entry/loop and reconciliation. Once the approved targets are consumed, polling, cron or restart cannot resume that job's ordinary pending tail. A separate explicit new prepare may do so. The nonce now binds the complete job/clip/previous-request target in the authenticated owner/book account CAS before asset admission, rejecting changed clips or jobs under the same key. Interrupted nonce binding and interrupted post-asset activation retain exact replay recovery.

Independent follow-up: `tests/book-audio-retry-unknown.test.mjs`, `tests/book-audio-service.test.mjs`, `tests/book-audio-portability.test.mjs`, and `tests/book-audio-routes.test.mjs`: **80 passed, 0 failed/skipped**, log `/tmp/leafhour-book-audio-retry-unknown-review-fixed.log`.

Authorization clarification from the root/user task: a different preexisting chapter job retains its independent whole-chapter authority. When the shared target becomes ready, that other job may continue its own originally accepted pending scope. The single-clip restriction applies to the approved retry job; it does not revoke independent subscriber tasks or other accounts' catalog work. The separate `/tmp/leafhour-book-audio-final-review-retry-subscriber.mjs` observation is therefore expected behavior under this clarified contract, not a blocking finding. No global subscriber pause is required.

### [P1] A pre-activation polling snapshot can overwrite an active retry's status

Location: `server/book-audio-service.mjs:124-125`.

Ordinary polls issued after activation correctly derive `generating` from pending/generating retry targets before considering untouched unknown chapter clips. However, `updateJob` computes status from its earlier job snapshot before entering the account CAS. A poll that read the old unknown job before retry activation can resume afterwards and store `unknown` over the actual current `generating` job, despite its now-present retry targets. The worker's subsequent execution-authority check sees an inactive job and denies delivery authority for the in-flight retry.

Confirmed by `/tmp/leafhour-book-audio-final-review-retry-poll-race.mjs`: pause a poll after it reads the pre-activation job; activate the one-clip retry and enter a held synthetic provider; resume the old poll; persisted state becomes `unknown` while `retryClipIds` still contains the generating target; the provider's captured execution authority returns false. The public response can misleadingly derive `generating` from the returned current retry list while the persisted status used by authority is unknown.

Required correction: derive the status within the mutation from the actual current job/retry target semantics, with conservative handling of any target state not included in the poll's earlier manifest snapshot. Add an interleaved old-poll-across-activation regression, preferably checking remote delivery authority as well as public status. This was communicated to the implementation agent; no real provider call was made.

### Final retry follow-up: polling race closed

The polling race is **closed**. `updateJob` now finds the actual current job inside the account mutation, refreshes the state of that job's retry targets into the manifest, and derives the persisted status from the current job. The targeted clip IDs are immutable members of the original accepted job's manifest, so the refresh neither adds text nor widens the request.

Independent final command:

```text
node --test tests/book-audio-retry-unknown.test.mjs tests/book-audio-service.test.mjs tests/book-audio-routes.test.mjs
53 passed; 0 failed; 0 skipped (including all 13 retry tests)
```

Log: `/tmp/leafhour-book-audio-retry-final-review.log`. Service syntax and tracked route whitespace checks passed. Also executed `/tmp/leafhour-book-audio-final-review-retry-poll-fixed.mjs`, preserving the exact controlled pre-activation-read/active-provider/late-poll interleaving from the original reproduction. It independently asserts persisted `generating`, the public generating response, and **true** from the provider's captured execution-authority check after the old poll completes. This check passed with synthetic WAV output.

The final retry review confirms one distinct new attempt per exact acknowledged unknown target, durable nonce conflicts on a changed clip/job/old-request identity, restart/poll-safe target-only handling for the approved job, retention of the previous unknown receipt and dispatch audit, and private purge rejection/cleanup. Independently authorized other chapter jobs retain their original scope; their normal continuation is expected behavior and is not authority granted by this retry. Real execution, provider authentication/credit responses, completion of the requested Walden clip, PR delivery, publishing and production acceptance remain the parent task's responsibilities and are not asserted by this review.

## Final provider-only correction: explicit quota errors

The final limited change at `server/book-audio-provider.mjs:84-91` was independently reviewed and passes. For HTTP 401/403 only, it reads at most 16 KiB through the existing bounded response reader and checks the exact parsed `detail.status === 'quota_exceeded'`. That known rejection maps to `insufficient_credits` with domain HTTP 402. Other credential errors, malformed or oversized bodies keep the prior credential classification; unrelated server responses do not gain this mapping. The original provider response/body/account message is not returned or persisted by this branch. It does not add another submission, retry policy, key change, payment, or generation scope.

Independent tests: `node --test tests/book-audio-provider.test.mjs tests/book-audio-retry-unknown.test.mjs` — **24 passed, 0 failed/skipped**, log `/tmp/leafhour-book-audio-provider-quota-final-review.log`. Provider syntax passed. Additional `/tmp/leafhour-book-audio-provider-quota-check.mjs` passed seven synthetic cases covering 401 and 403 quota responses, permission errors, a differently cased code, an over-16-KiB body, malformed JSON and an unrelated HTTP 500. Each called only the synthetic fetcher once and exposed no body sentinel. The previously reviewed target-only retry and nonce guards remain present; no additional scope/retry change was found.

The root reports that the separately authorized real retry was admitted once and then rejected for exhausted provider quota, and that generation has been stopped without topping up. That live outcome is root-supplied context, not an independent live verification by this reviewer. Remaining Walden preparation must be described as quota-blocked rather than completed. This source review remains non-production evidence and does not assert a new live retry or successful completion.
