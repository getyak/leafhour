# Singapore Data Migration Implementation Plan

> Execute in this session with independent review before production switching.

**Goal:** Move Leafhour PostgreSQL data, Supabase Auth and private Storage to the existing Singapore VPS, preserving accounts and all data, then restore Web/iPhone use.

**Architecture:** Keep the current application and public origin. Run a resource-bounded, loopback-only Supabase core on the VPS; migrate through a verified source snapshot and file transfer. Retain the source project and immutable rollback references. Build/test on the Mac; the VPS runs services only.

**Tech Stack:** Official pinned Supabase PostgreSQL 17, GoTrue, PostgREST, Storage API and gateway; existing Caddy/Cloudflare Tunnel.

## Constraints

- No billing/plan changes. No deletion of source, unique history, identities, books, sessions or provider uncertainty receipts.
- Preserve account UUIDs, password hashes, identity links, original bytes, stable passage IDs, translations and private records.
- Private dumps, keys and object files stay outside Git in protected storage; stdout contains only bounded metadata.
- Keep unrelated VPS services and public 443 intact. Use one migration/deploy lock and persist intent before switching.
- If a source export route fails, inspect existing credentials/dashboard/database/backup access; do not replace accounts or declare an incomplete export complete.

## Tasks

- [x] Inventory source project/configuration, schemas, users and objects; verify access despite quota restriction and capture baseline manifests.
- [x] Prepare pinned minimal core services with resource limits and loopback ingress; secure operator-only exports and backups.
- [ ] Export a consistent DB snapshot plus Auth data and provider config; transfer all objects through supported APIs with hash manifests.
- [ ] Restore in isolation, prevent copied cron/webhook dispatch, compare table/account/object counts and hashes, and verify authentication and ownership.
- [ ] Independently review implementation and migration receipts; fix confirmed P0/P1 before switching.
- [ ] Drain source/application writes and reconcile delta; record rollback, atomically update backend dependency configuration, then restart only owned services.
- [ ] Verify public HTTPS, login/library and file reads, privacy isolation, native UI login/relaunch and Web flows. Record physical-device limits accurately.
- [ ] Deliver PR/Linear tracking and gates without relabeling failed hosted CI; preserve rollback/evidence and clean only task-owned rebuildable artifacts.

## Review focus

- Auth schema/version differences, encrypted MFA fields, password hashes, existing refresh tokens and app opaque sessions.
- Blob manifests/chunks, storage metadata, object versions and referenced generated resources.
- All-user ownership consistency and no access to other accounts during designated-account acceptance.
- Restored schedulers/leases must not duplicate uncertain external operations.
- Missing source bytes or unverified restore blocks production switch.
