# Singapore data services

This runs the existing hosted-store/Auth interfaces against a pinned, self-hosted Supabase core on the Singapore runtime server. Software is prepared on the Mac. No CI or application compilation is added to the VPS.

The official upstream inputs are pinned and hash-listed in `upstream.json`. The Quadlet units use the existing Podman installation, one private network, persistent PostgreSQL and Storage directories, bounded memory, and loopback-only ports 18430/18432. The gateway is not an unauthenticated public database listener. Credentials live in root-only `/etc/leafhour-data/*.env`, never in this tree. Retain the source project and all original identities/data.

Install the reviewed configuration under `/opt/leafhour-data/config`, the Quadlet files under `/etc/containers/systemd`, and use root-only `/var/lib/leafhour-data` for data. A fresh database is an isolated candidate: restore and verify before changing application dependency configuration. `cron.launch_active_jobs=off` prevents copied database schedules from firing in the candidate. Inspect restored schedules and uncertain application jobs before deciding which production schedules to enable.

Full acceptance requires a consistent source dump, all Auth identities/password hashes, source/target table and object manifests, verified object bytes, isolated actual login and ownership checks, a durable rollback record, and public Web/native verification after switching. Missing files or unverified source exports block activation. Storage metadata alone does not contain object bytes.

Operational secrets, private dumps and detailed all-account manifests stay in private operator storage. The source project must not be deleted or overwritten as cleanup. Do not run broad container prune or remove persistent directories.


Before first database start, populate the bind-mounted `db-config` directory with the selected image’s `/etc/postgresql-custom` contents, and set its owner to that image’s actual PostgreSQL UID/GID (verified as 100:101 for 17.11.0.019). An empty bind mount hides required configuration files. A root-owned, non-writable mount prevents the image from creating its encryption root key. Keep the generated `pgsodium_root.key` with the persistent database recovery material; it must never be replaced on an initialized database.

The compose baseline uses an older database patch version. `runtime-overrides.json` explicitly pins the compatible prebuilt 17.11 image used by this migration. The derived gateway template disables request access logging, and non-database containers disable their logs to prevent OAuth codes, signed URLs and authentication data from being recorded.

`pg_dump` alone does not export PostgreSQL roles or decrypt Vault data. Preserve owners and ACLs, provision only missing required roles without external login unless needed by a configured service, and safely re-encrypt nonempty Vault rows under the target key while preserving IDs and verifying plaintext equality. Keep source/target secrets outside source, tickets and logs. Apply a deliberate final write freeze and reconcile delta before switching.


After the final source export/delta check, set the temporary export role to `NOLOGIN`, revoke its read role, confirm its connections have ended, drop it, and read back that it no longer exists. Expiry alone does not terminate existing connections.

Disabling cron does not disable the pg_net background worker. Inventory the source network request queue and external-effect triggers before each restore. A nonempty queue or uncertain provider receipt requires explicit reconciliation and candidate egress isolation; do not let the copied database replay pending HTTP requests.

Quadlet's container `EnvironmentFile` is passed to Podman's `--env-file` parser. Use literal `KEY=value` lines, without shell quotes, and reject CR/LF in individual values. Shell-style quotes become part of the container value and can prevent Auth from starting. Managed Auth `*_CONTENT` email-template fields are not self-hosted GoTrue template URL settings; preserve their original input separately and configure the supported template URLs before accepting email flows.

For already-restored Storage rows, ordinary API/S3 upserts create a new version and update ownership/metadata. Recovering a proven local byte-for-byte copy while retaining the restored row requires the pinned official file backend's tenant/bucket/key/version layout and metadata xattrs. Use an independently reviewed operator helper under an exclusive candidate lock, reject existing mismatched bytes, and verify the source hashes, API download hashes and full Storage row fingerprints. The November 23 replay verified the complete baseline inventory. The final active-source rows and bytes still require reconciliation before activation.

## Isolated HTTPS and acceptance

Prepare the gateway on the Mac with `prepare-gateway.py --templates-dir <private-template-directory> --output <private-output-file>`. Install its credential-placeholder JSON at `config/gateway/lds.generated.template.json` and the 13 original HTML bodies in `config/mail-templates` before starting the reviewed Quadlet. Validate the full resulting listeners with the pinned Envoy binary and readable template mounts; static validation fixtures must contain fixture credentials only. Do not put instantiated email codes or real keys in a validation log.

The exact `data.leafhour.com` vhost exposes reviewed Auth operations and only GET/HEAD redemption of signed downloads and PUT redemption of signed uploads in `reader-originals`. A signature query is required; the Storage service validates its expiry, purpose and exact object. Signature creation, unsigned object access, bucket/list/S3, REST and admin operations stay private. Storage browser origins are limited to the exact production, data and acceptance origins; native requests without Origin are allowed. Keep gateway/tunnel access logging disabled and pin the tunnel origin Host explicitly to `data.leafhour.com`; otherwise a forwarded Host could select the private wildcard vhost. Private template port 8001 has no published port or tunnel route.

The independent application uses `LEAFHOUR_AUTH_ACCEPTANCE=1`, exact origin `https://acceptance.leafhour.com`, port 18341 and data-directory basename `leafhour-auth-acceptance`. Its Web front door can reuse the existing Caddy configuration on 18342. The app validates `SUPABASE_URL=https://data.leafhour.com` and `SUPABASE_INTERNAL_URL=http://127.0.0.1:18430` before constructing services. Only the fixed Auth/read-only account API list is admitted; no background ingestion/audio or generation service is started. Billing/observability are off and arbitrary production environment keys are removed. Keep candidate signup disabled and preserve source signup policy separately for the final activation decision.

The native Debug-only `LEAFHOUR_AUTH_ACCEPTANCE_ORIGIN=https://acceptance.leafhour.com` selects a separate credential account and support directory. Release builds retain the production origin and credential namespace. This does not authorize an iOS release or replace physical-device acceptance.

Set `SUPABASE_MIGRATED_AUTH_ISSUER` to the exact former HTTPS `/auth/v1` issuer when switching providers. It is only a refresh hint for persisted old-issuer access JWTs, including those with a nominally future expiry. It never authorizes decoded claims: the destination must validate the actual refresh credential and return the persisted UUID. The existing lease/revocation/owner checks remain in force. A previously revoked or expired provider session must not be revived. Verify a live designated-account session after the final frozen-source export; fresh password login alone does not establish old-session continuity.

## Object recovery and cutover preflight

Keep the full original row manifest, source project reference, object count and native snapshot digest in a private `recovery-manifest.json`, sorted by object ID. Pin the file's SHA-256 from the reviewed restore receipt. The current manifest contains 782 objects, all at most 8 MiB; the helper supports the actual originals, chunk keys and upload-reservation shapes. An unsupported future shape/size fails closed and needs review, not an unchecked path relaxation. Source credentials must come from a protected original-environment copy whose project matches the manifest, not the candidate's environment.

The reviewed helpers run on the isolated runtime host, without compiling the app or running CI there:

```sh
python3 "$ROOT/recover-objects.py" \
  --root "$ROOT" --manifest "$ROOT/recovery-manifest.json" \
  --manifest-sha256 "$MANIFEST_SHA256" \
  --source-env "$ROOT/source-storage-read.env" \
  --helper "$ROOT/restore-object.cjs" --helper-sha256 "$HELPER_SHA256"

python3 "$ROOT/preflight.py" \
  --manifest "$ROOT/recovery-manifest.json" --manifest-sha256 "$MANIFEST_SHA256" \
  --source-commit "$CANDIDATE_COMMIT" \
  --acceptance-receipt "$ROOT/independent-acceptance.json" \
  --final-delta-receipt "$ROOT/frozen-delta.json"
```

Recovery holds the shared exclusive candidate lock, rejects metadata drift, reads the source without redirects, and stops immediately on 402 (exit 20). It validates original size/MD5 and computes SHA-256 before publishing a private cache checkpoint and bytes. A checkpoint binds the complete original row, including version and metadata. A restart verifies and uses that cache before requesting the source. Existing backend bytes are never overwritten; restored bytes are read back through the API and all object rows must remain identical. Actual filesystem absence is checked independently: a restored row with missing bytes returns an upstream 500 in this pinned backend, and arbitrary API failures must not be treated as file absence.

Preflight only reads actual backend/API bytes and metadata and validates trusted collector receipts. A missing object, unavailable existing object, metadata drift, missing/stale receipt or failed independent acceptance returns nonzero and `activationAllowed: false`. The November 23 baseline result was 782 verified, 0 missing, 0 unavailable, and activation denied pending final reconciliation and acceptance. See the [migration verification](../../docs/verification/2026-11-15-singapore-data-migration.md#23-november-recovery-and-source-reconciliation).

Before producing the final trusted receipts:

1. Save immutable source/target deployment, environment, tunnel, provider, native snapshot and encryption-key recovery references. Keep originals and the disabled legacy publisher's state/witness. Preserve any target-side acceptance changes separately; they do not supersede source history.
2. Freeze and drain all owned source writers, authentication entry points and executors. Record the managed Auth and Storage boundaries, database writer fence, cron/pg_net queues, refresh leases and uncertain provider jobs. Fence issuance of new signed uploads first and verify that existing upload reservations and signatures have expired or drained. A signed upload can remain valid for two hours. Stopping the app and changing the database's transaction default still leave independent managed write paths. Preserve queues and uncertain provider receipts for reconciliation. [Signed upload duration](https://supabase.com/docs/reference/javascript/file-buckets-createsigneduploadurl) · [Managed database write-freeze limitations](https://supabase.com/kb/troubleshooting/putting-a-project-in-read-only-mode-or-freezing-writes-during-a-migration-b5a2c7)
3. Export and restore the final database/Auth/object delta, including refresh/session rotations since the first snapshot. Pause the acceptance application during final restore because its authentication routes share the candidate database. Re-encrypt Vault under the retained target key, compare logical plaintext hashes and record the destination signup policy against the source. Match normalized logical table manifests and recheck source drift while the freeze is active. Compare table manifests before the old-session refresh probe and account for the probe's subsequent exact session changes.
4. Collect complete object-byte and real account/Web/native/provider/signed-file acceptance. The acceptance receipt must name the actual candidate source commit and keep failed/unobserved checks false. `frozen-delta.json` needs a capture within five minutes, the correct source project, observed frozen/drained conditions, zero pg_net/uncertain jobs, the exact Storage manifest hash and equal logical source/target table-manifest hashes. Independent acceptance must be within 24 hours and include all checks enumerated in `preflight.py`.
5. Only after all gates pass, perform the separately recorded production environment/deployment change and same-origin HTTPS/book/account acceptance. Retain the old environment and source. Any rollback after new target writes must reconcile those writes first; switching back blindly can discard new reading history.

Temporary export roles must again be retired and read back absent after the final export. The existing iPhone production origin can remain `https://leafhour.com`; server-only dependency changes do not require a new native package. No final freeze, complete-file activation or production acceptance has been performed yet.

## PostgREST memory

The REST container has a 256 MiB RAM limit. Podman's 384 MiB combined limit keeps the swap allowance at 128 MiB on hosts with swap. Neither setting reserves memory or enables host swap. Shelf reads can overlap across books and a single document can be large, so a row limit alone cannot bound memory use.

For an existing deployment, compare the installed REST Quadlet with the reviewed source and check host headroom first. Stage the new unit with its network file and validate it with `QUADLET_UNIT_DIRS=<staging-directory> /usr/lib/systemd/system-generators/podman-system-generator --dryrun`. Install just the REST Quadlet in the configuration mirror and system unit directory, then run `systemctl daemon-reload`. For a running container, apply the same limits with `podman update --memory=256m --memory-swap=384m leafhour-data-rest`. Reloading systemd alone leaves the running container's limit unchanged.

Verify the generated unit and inspect the running container's own cgroup v2 directory using its PID and `/proc/<pid>/cgroup`. Check `memory.max` (268435456), `memory.swap.max` (134217728), `memory.current`, `memory.peak` and `memory.events`. Compare the container ID, process start time and OOM counters before and after a normal shelf read. For rollback, restore the previous Quadlet copies and reload systemd. Only lower the live limit when usage is safely below the previous ceiling.
