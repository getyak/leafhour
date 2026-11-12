# Singapore production migration execution plan

**Goal:** Consolidate deliverable changes and make the owner's Singapore VPS the production runtime for Web and the existing TestFlight backend at `https://leafhour.com`.

**Authorization:** The maintainer requested source synchronization and production migration on 2026-11-12. Routine implementation, review, PR/CI/merge and production cutover are authorized. Preserve accounts, runtime data, unrelated work, existing services and rollback references.

**Build boundary (2026-11-13):** Tests, compilation and uploads run on the owner's Mac. The VPS only runs the backend and Web front door. The abandoned self-hosted CI/VM preparation is stopped; no VM was booted. The unresolved Actions budget gate is recorded separately from actual local verification. Tracking: [GET-522](https://linear.app/getyak/issue/GET-522/move-leafhour-production-to-the-singapore-vps), [PR #415](https://github.com/getyak/leafhour/pull/415).

**Architecture:** Move the current hosted production composition first: the existing portal, Supabase Auth/domain store and background workers run under a dedicated Linux user; a separate loopback Web front door is reached through a dedicated Cloudflare Tunnel. Existing Supabase database and private Storage locations remain unchanged. The Mac's split API/Agent trial is not substituted for newer hosted production capabilities. A future split-executor migration has its own independent dispatch-log and task-recovery prerequisites.

**References:** `AGENTS.md`, `_briefs/data-ownership.md`, `deploy/README.md`, `docs/hourly-publishing.md`, `docs/hourly-publishing-cutover.md`, `docs/ios-testflight-release.md`, and the adjacent verification record.

## 1. Consolidate source

- [x] Inspect all local/remote branches, PRs, main and registered worktrees before changing files.
- [x] Fetch/prune origin and fast-forward the clean main checkout.
- [x] Independently review non-ancestor remote branches and dirty non-archived worktrees; retain explicitly abandoned, superseded and private recovery histories without reinserting old behavior.
- [ ] Deliver the Linux entry, service definitions and source audit through a reviewed PR; wait for current applicable CI and verify the actual merge.
- [ ] Refresh primary main after delivery and read back local/remote equality.

## 2. Prepare the host

- [x] Find and use the existing authorized MacBook SSH reference without copying its key.
- [x] Verify Debian 13/x86_64, Singapore IP placement, resources, existing services and the occupied 443 listener.
- [x] Pin and checksum-verify Node 22.23.3 Linux x64; retain the existing public 443 service.
- [ ] Install low-privilege application/Web/tunnel services using immutable, checked software exports from the verified source commit. Existing repository visibility is PRIVATE; do not alter it or transfer private Git recovery history.
- [ ] Reconstruct the existing production environment from protected project-owned sources; validate required field presence and provider egress without logging values.
- [ ] Preserve encrypted backup/recovery references and existing Supabase account/object identities. Do not reset, reimport or migrate real libraries as part of changing execution hosts.

## 3. Verify a candidate

- [ ] Start the hosted entry with `LEAFHOUR_CANDIDATE_READONLY=1`. Its finite route list permits health/version, SSR and session identity; library/book reads can repair deferred import handoffs; library, book, ingestion and audio routes remain blocked. Merely withholding DNS is not an execution pause.
- [ ] Verify commit-bound health, real SSR, static JS/CSS/worker assets, private-path denial, unauthorized data rejection and the designated test account's unchanged identity using an existing valid session; verify its library after activation.
- [ ] Validate Cloudflare Tunnel connections without routing public production traffic to the candidate yet.
- [ ] Capture the previous DNS/HTTPS/Vercel release, existing publisher DB/witness/lock and Mac runtime state. Inspect outstanding domain jobs/leases and preserve uncertain dispatch results; do not replay them.

## 4. Switch and accept

- [ ] Inspect and drain in-flight Vercel hosted requests/background work separately from stopping the old Mac executor. Record the last old-host dispatch and its terminal/uncertain receipts before enabling new work; changing DNS or disabling the publisher alone does not prove drain. Respect the existing domain CAS/lease and uncertain-result contracts.
- [ ] Keep the old hourly publisher disabled and preserve its DB/witness. Do not enable or reseed GET-314, advance `production`, submit another Vercel deployment, or run two publication chains in this migration.
- [ ] Set the verified VPS runtime active, then update only the production Web DNS records to the dedicated tunnel. Keep mail records, callbacks, cookies, data ownership, old draft-recovery origins and public/private authorization intact.
- [ ] Verify public DNS and HTTPS externally, exact source identity, login, account/library continuity, public reading, private records and existing voice/AI capabilities. Use only bounded, explicitly scoped generation probes and retain cancellation/unknown receipts.
- [ ] Confirm the installed TestFlight backend configuration still targets `https://leafhour.com`; verify actual device use if a controllable physical device is available. Otherwise record physical acceptance as unverified. Do not claim a new Apple upload or force a binary rebuild for a hostname-preserving runtime migration.
- [ ] Verify restart/health behavior and preserve the previous runtime/DNS rollback route. Application rollback never reverts user data or database migrations.
- [ ] Record the VPS as the default production target and document the update/rollback operation; preserve the intended one-per-hour publication ceiling without silently replacing the existing publisher's durable state.
- [ ] Update Linear with delivery and acceptance evidence when available; never close a blocked or unaccepted issue. If unavailable, retain the exact write failure in the current delivery record.
