# Singapore database/Auth/Storage migration: isolated restore

Date: 2026-11-15 (Asia/Shanghai). **In progress. Production has not switched, and Web/iPhone recovery has not been accepted.**

The owner explicitly requested the full data-layer migration after the earlier execution-host-only move left the production application dependent on restricted managed Supabase services.

## Actual work completed

- Exported a consistent native PostgreSQL custom archive, including owners and ACLs, through a temporary read-only export role with BYPASSRLS, `pg_read_all_data`, a two-connection limit and a 24-hour expiry. No existing database password was reset. Connection used the provider CA with hostname verification. The full archive is 68,185,229 bytes, SHA-256 `2d8d2a04fe7006e1a13a75c6cb0752a1ffd1efd034f271da2a38cec81e31c140`, held in protected operator storage on the VPS. An additional encrypted external copy is still transferring and is not yet verified.
- Started an isolated, persistent PostgreSQL **17.11** instance on the Singapore VPS with the official prebuilt image. No VPS build or CI service was added. Prepared the existing Podman runtime with its missing DNS helper package; package simulation and execution added only that package without upgrading other packages.
- Restored the full archive transactionally. Missing required internal roles were provisioned without external login. Existing account UUIDs, password hashes, identities, business documents, functions, RLS and grants were retained by the restore.
- Compared 56 source/target tables using row counts and deterministic content fingerprints. **55 matched.** The only mismatch was `cron.job_run_details`: the source had added five runtime-log rows after the snapshot. This is a pre-cutover comparison, not a completed final delta reconciliation.
- The restored snapshot contains **7 users, 8 identities, 6,667 business documents and metadata for 782 objects**. Source object metadata totals 819,564,009 bytes. File bytes have not been transferred.
- Safely exported the two nonempty Vault values via the authorized administrative connection, re-encrypted them under the persistent target encryption key while preserving IDs/metadata, and compared plaintext values in memory: **2/2 matched**. Secret values were not put in source or tickets.
- Started the pinned Auth, PostgREST, Storage and gateway services on a private network. Only loopback ports 18430/18432 are published. Auth health/settings, service-role REST reads and Storage bucket metadata returned 200. Anonymous business-document reads returned an empty result.
- The designated test account signed into the candidate with its existing Keychain password, returned the same UUID/email as the source, and the temporary verification session was logged out (204). This is an actual candidate API test, **not native UI or production acceptance**.

## Safety and review fixes

The independent review found and resolved the gateway Entrypoint format and full-URL access logging issues. The derived gateway template disables request access logs; non-database container logs are disabled. The upstream manifest distinguishes the annotated tag object from the actual source commit, and retains the upstream license.

Fresh bind-mounted database configuration must be populated from the selected image and owned by its verified PostgreSQL UID/GID (100:101). This was corrected during candidate startup. Failed empty candidate initializations were retained separately; they contain no imported user data. The working database and its generated encryption key are persistent.

Database cron execution is disabled in the candidate. The source network queue and large-object inventory were both zero at export. Production switching still requires a fresh drain/lease/queue review and final delta reconciliation. No production app, Web or tunnel service was restarted for this candidate.

## Current blockers and remaining work

1. The managed source Free organization returns 402 for cached/uncached egress violations on public Storage, the dedicated Storage hostname, and the official dashboard Storage API. There is no downloadable managed database backup. The database could be exported independently, but **all original object bytes still need a supported download path**. Temporary Pro authorization (first period at most USD 40, keep spend cap, cancel paid renewal after verified migration) was requested; no subscription change has been made.
2. The Auth configuration API returns non-usable digests for the Google, Apple and SMTP secrets. Those digests were removed from the candidate configuration. The current Google Cloud account lacks access to the existing OAuth project. Original provider credentials or an authorized existing provider configuration route are required. Candidate social sign-in and new signup are intentionally disabled pending correct configuration; their original settings are retained privately for migration.
3. Transfer and hash-check all current objects and any actual historical versions, preserve bucket/object ownership and metadata, configure the owned HTTPS data endpoint and provider callbacks, then verify the complete application against the restored candidate. Do not activate a metadata-only Storage copy.
4. Freeze/drain source writes, reconcile the final database/object delta and uncertain jobs, preserve durable rollback references, and only then switch the production dependency configuration.
5. Recheck public HTTPS, the designated account’s real library and representative book/file reads, anonymous/account isolation, Web UI and the native QA app login/relaunch. Physical-device acceptance must be recorded separately.

Linear MCP issue creation repeatedly failed at server startup. The fallback browser created [GET-574](https://linear.app/getyak/issue/GET-574) for this migration; status and label readback remain pending at this checkpoint. Related original migration: [GET-522](https://linear.app/getyak/issue/GET-522). The diagnostic report remains [PR #421](https://github.com/getyak/leafhour/pull/421). This migration must stay in progress until data transfer, activation and acceptance are actually complete.

See `infra/supabase` for the reviewed runtime inputs and initialization requirements. Private dumps, passwords, tokens, detailed all-account manifests and recovery keys remain outside Git. The original managed project and production dependency configuration remain intact.
