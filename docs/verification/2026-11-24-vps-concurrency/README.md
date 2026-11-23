# Leafhour VPS acceptance and load plan

Web and iOS use `https://leafhour.com`. The Singapore VPS serves the application, PostgreSQL, Auth, and object storage. Server-side PostgREST and Storage calls use the loopback gateway. Auth and signed file transfers use `https://data.leafhour.com`. Google and Apple return to its `/auth/v1/callback`. The former issuer value is compared locally to decide when to refresh migrated sessions against VPS Auth.

## Release acceptance

| Scenario | Actions | Pass condition |
| --- | --- | --- |
| Web | Sign in with the designated QA account, open the private shelf and an imported book, navigate, reload and sign out | Stable account and book IDs, visible original text, durable records, and revoked temporary session |
| iOS | Use the designated account on the registered simulator, open the same book, navigate, background and relaunch, then reconnect after a brief network interruption | Same book and server account, stable reading state, no repeated operation or unexpected sign-out |
| Storage | Upload a synthetic TXT and download it with the service-issued link. Use EPUB and text PDF fixtures in isolation. Exercise a scan job with a provider stub | Expected origin, byte count and SHA-256 match. An unsigned user cannot retrieve the private original |
| Data sync | Save a note and reading position in Web, reopen in iOS, add a second note in iOS, and reload in Web | Each note appears once. An out-of-date position gets an explicit conflict. No silent overwrite, foreign account access, or successful response for an uncommitted write |
| Authentication | Follow password, Google and Apple return paths with approved identities. Restart the app and exercise session expiry and refresh in isolation | Same account and library across relaunch and refresh. Revocation works. Simultaneous expiry across two server instances uses the existing refresh lease |
| Recovery | Rehydrate a consistent database dump and the corresponding object versions into an isolated target. Verify Auth identity, documents, object paths, lengths, bytes and metadata | Complete matching inventory, usable auth and byte-for-byte original recovery. Record duration and the age of the newest recovery point |

## Observed production checks

On November 24, 2026, production reported source `5411cca6f15842230843997675fe39181f3651fc`. Chromium signed in through the password form as the designated QA account and rendered its shelf and a synthetic private TXT. The signed upload and download used the VPS data hostname, and the downloaded SHA-256 matched the input. The anonymous range was denied. The signed-in browser saved and reread a private test note, then revoked its own session. Browser network observation found no requests to the former hosted Supabase hostname.

The upload took 3.44 s from reservation through finalization. The browser observed 5.35 s from navigation to shelf and 6.12 s from navigation to visible private text on the successful rerun. Three concurrent pairs of authorized range requests returned correct bytes in 342–1,470 ms. This was a small production smoke on the pre-optimization release.

Two independent sessions following the Web and iOS request protocols observed the same existing browser note. Both submitted a new note concurrently, and each session then read both new notes exactly once. The temporary sessions were revoked. Google and Apple authorization initiation returned their expected providers and the VPS callback. Both probe flows were cancelled before authorization.

After the old Supabase Cloud project was paused, a second Chromium run passed password sign-in, private shelf and source rendering, existing note readback, signed original SHA-256 validation, and logout. Six original ranges completed in 293–477 ms during that smoke. The cloud dashboard confirmed the project was paused.

The focused hosted, native reading-copy, library, upload and progress selection passed 92 tests. Eighteen CI and release-contract tests also passed. GitHub Actions was prevented from starting by its budget. Native UI, wider isolated deployment profiles, large-file recovery timing, and saturation capacity require separate evidence.

## Load profiles and first targets

Treat these as acceptance hypotheses. Run the staged profiles on a production-shaped isolated deployment with synthetic owners and generated files. Take three comparable samples of each profile and record client region, release SHA, resource limits, and whether caches were cold. Until there is real traffic history, interpret each concurrency step as an experiment with an explicit workload.

| Profile | Workload | Initial pass criteria |
| --- | --- | --- |
| Production smoke | One normal test-account login and a few reads, at most two in flight. One synthetic upload, range read, downloaded SHA-256 and a reversible data check | Every expected response succeeds. No user content, credentials or signed URLs in the receipt. Treat samples as observations |
| Common path | Ramp 5 → 10 → 25 simulated readers, five minutes per step after warm-up. Use 40% shelf/manifest, 35% chapter, 20% 64 KiB range, and 5% position or note writes. Mix popular books with unrelated owners | At 25 readers, p95 ≤ 750 ms for shelf/manifest, ≤ 900 ms for chapters and ≤ 800 ms for 64 KiB ranges. Request errors < 0.5%, p99 ≤ 2 s for each read route |
| Cold burst | Start 10, 25, then 50 ranges in a single wave. Repeat for one, ten and fifty metadata keys with two app instances, then repeat warm | Same-file cold wave issues at most one HEAD and one manifest GET per instance. Warm wave requires zero layout requests. All bytes and `Content-Range` values match |
| Data contention | Two instances with 2, 5 and 10 writers per book. Compare a shared book with one book per writer. Replay a lost response, an old position revision and simultaneous session refreshes | Zero lost or duplicate acknowledged writes and zero cross-account records. Intended stale writes return 409. p95 ≤ 1 s for successful record saves |
| Import and download | Run 1, 2 and 4 simultaneous users with 1 MiB TXT, 20 MiB EPUB and 100 MiB text PDF. Interleave range reads from ten readers and restart a worker once. Use synthetic queues and a stub for paid providers | Every completed file matches its SHA-256. Restart retains durable receipts. Reading p95 rises by at most 25% against the 10-reader control |
| Soak and failure | 25 readers for 60 minutes. Introduce a bounded delayed/failed Storage lookup, then restart one app instance | Errors recover after injection, with no continuously rising memory, connection count or work backlog. Suggested recovery target ≤ 2 minutes after dependencies return |

Record p50/p95/p99, completed requests/s, status and timeout counts by route, and concurrency. Count expected 401/404, 409 and 429 decisions separately from availability errors. Use an independently measured arrival rate and enough samples per route for tail percentiles. Collect Node heap/event-loop delay, PostgreSQL active connections and lock waits, service RSS, VPS CPU and available memory, object-store request counts and queue age.

For staged load, stop ramping and drain the fixture workload after a data-integrity failure, repeated health failures, more than 1% unexpected errors over one minute, CPU above 80% for three minutes, available memory below 512 MiB, or PostgreSQL connections above 80% of the configured limit. Record the last passing step and rerun from that step after diagnosing the limiting service. Restart and failure injection belong on the isolated deployment.

## Range-read improvement

Concurrent reads of one cold storage path and expected file digest share the pending layout lookup inside each application instance. The existing five-minute layout cache remains bounded. A failed lookup is removed so the next authorized request can retry. Each original range still receives its own request and validation. Book ownership and the requested digest are checked before the store call.

Run with Node 22 and installed project dependencies.

```sh
node tools/benchmark-hosted-ranges.mjs /absolute/path/to/baseline/deploy/hosted-store.mjs
node tools/benchmark-hosted-ranges.mjs
node --test tests/hosted.test.mjs tests/library-personal-http.test.mjs tests/native-reading-copy.test.mjs
```

The benchmark uses the real hosted store module with an in-process storage fixture. Its metadata service has four slots and 8 ms of fixed delay per HEAD/manifest request. A data range has 2 ms of fixed delay. Each request validates 64 KiB. The distinct-key cases reuse one physical fixture part. Timings illustrate queueing under this fixed workload.

| Simultaneous reads / keys | Cold metadata requests before → after | Cold p95 before → after |
| --- | --- | --- |
| 10 / 1 | 20 → 4 | 49.5 → 21.4 ms |
| 25 / 1 | 50 → 4 | 206.3 → 21.4 ms |
| 50 / 1 | 100 → 4 | 244.2 → 23.2 ms |
| 50 / 10 | 100 → 40 | 220.8 → 94.2 ms |
| 50 / 50 | 100 → 100 | 222.1 → 225.6 ms |

Both revisions completed 372 cold and warm requests with zero errors. Each warm phase performed zero metadata calls. The measurements apply to this fixture. Production capacity requires the isolated networked profiles above.

## Improvements driven by the next measurements

1. If cold multi-book waves dominate, measure layout misses by a bounded key class. Evaluate an upstream concurrency cap and a short queue for layout requests against the 50-key control, with explicit timeout and retry behavior.
2. If import spikes delay reading, track queue wait by workload and limit background import slots before increasing overall capacity. Compare staggered ingestion against the mixed-load control.
3. If write retries or lock waits dominate, measure CAS retry counts by record type. Profile those transactions and consider smaller independent write units only where existing merge and receipt semantics permit it.
4. If shelf or chapter p95 stays high while the host has headroom, profile database reads, payload bytes and decompression. Prioritize a measured query or transfer improvement and repeat the same stage before raising any target.

## Old hosting retirement

Check that Web, iOS, OAuth redirects and signed objects resolve through the VPS. The old issuer compatibility setting is a local comparison. The retired Supabase Cloud project has been paused. Preserve its rollback availability until permanent retirement is approved. The separate VPS recovery copy preserves 786 frozen object versions with byte and extended-attribute verification, paired with the existing verified database snapshot. Supabase's database backup contains Storage metadata. Save and test the corresponding bytes separately. [Supabase project deletion and recovery guidance](https://supabase.com/docs/guides/platform/delete-project)

The previous Vercel runtime serves legacy recovery pages at the old browser origin. Its API is fenced. Browser-local drafts are scoped to that origin. Preserve same-origin export access until those drafts can still be recovered after old-host removal, then retire the old delivery configuration. Publishing a static copy at a different hostname cannot read the original browser storage.
