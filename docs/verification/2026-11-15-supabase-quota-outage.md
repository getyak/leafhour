# Leafhour access failure: Supabase egress restriction

Observed on 2026-11-15, approximately 19:15–19:20 Asia/Shanghai. This is a diagnosis, not a recovery receipt.

## Confirmed cause

The production Supabase project rejects Auth and Storage requests with HTTP 402. A bounded, read-only request from the Singapore VPS using its existing production configuration returned:

> Service for this project is restricted due to the following violations: exceed_cached_egress_quota, exceed_egress_quota. The project owner must upgrade their plan or remove spend caps to restore service.

The same restriction was observed on `/auth/v1/settings`, `/auth/v1/health`, and `/storage/v1/version`. No credentials, cookies, user records, or private book content are included in this report. A separate anonymous REST root probe returned 401 `Secret API key required`; that probe does not establish database availability.

The failure reaches Leafhour through `auth.capabilities()` in the session route (`server/portal.mjs`), which calls Supabase's Auth settings endpoint (`deploy/hosted-auth.mjs`). Its generic upstream error mapping turns the supplier's 402 into HTTP 400 `auth.error.incomplete`, displayed as “登录未能完成，请重新尝试”. This explains why a healthy process can still fail to open the authenticated application. No password attempt was needed to reproduce it.

## What still worked

- The Singapore VPS had been up for ten days. Its hosted, Web, and tunnel units were active, each with `NRestarts=0`; the hosted process had been running since November 13.
- VPS available memory was approximately 3,454 MiB, swap usage was zero, and root filesystem free space was approximately 43 GiB. No OOM entry was returned by the bounded kernel-journal check.
- Public `/`, `/healthz`, `/version`, the public CSS asset, and anonymous `/api/library` returned 200. Health identified source `b49f8a3f530a3a422e07769127a62a0d76d1e168`, `readable: true`, and `candidateReadOnly: false`.
- Direct IPv4, direct IPv6, and the Mac's existing proxy path succeeded. Browser-style and iOS-style request headers succeeded on the homepage and health endpoint.
- `/api/auth/session` consistently returned 400 across browser-style and iOS-style headers, with and without browser Origin/Referer headers.

Python's default User-Agent received a separate Cloudflare 1010/403 response on the homepage. Browser-style homepage requests and API requests passed that edge check, so this is not the confirmed cause of the Auth 402. Do not disable general site protections based on the Python probe.

The tunnel unit suppresses stdout/stderr. An empty journal is therefore not evidence that no transient network interruption occurred. Browser automation was unavailable due to a tool connection timeout; no interactive browser, real-account login, or physical-device acceptance is claimed.

## Recovery and remaining uncertainty

Supabase's [egress documentation](https://supabase.com/docs/guides/platform/manage-your-usage/egress) says a restriction clears at the next billing cycle, or immediately after a plan upgrade or disabling the Spend Cap. Its [HTTP status reference](https://supabase.com/kb/troubleshooting/http-status-codes) documents 402 quota restrictions. Reducing future requests does not subtract already accrued egress.

The current plan, actual usage totals, billing-cycle boundary, onset time, and source of the excess traffic were not obtained. Do not infer a specific bill, a Free/Pro plan, or blame a particular feature from the restriction message alone. Supabase MCP was unavailable, so no dashboard usage or organization configuration was read.

The next action requires the owner to select a billing/allowance remedy in the existing Supabase organization. No plan, Spend Cap, DNS, service configuration, or runtime was changed, and no service was restarted. After the restriction is removed, recheck upstream Auth/Storage, the public session endpoint, the designated test account's actual library, and affected iOS/Web flows before declaring recovery. A separate follow-up can improve the misleading 400 error mapping and dependency health reporting.

Linear issue creation through the preferred connector failed because its MCP server could not start. No issue, `need human` label, or status write is claimed. This report records the blocker and required owner action until tracking becomes available. The outage remains unresolved.
