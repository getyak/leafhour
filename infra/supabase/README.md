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

For already-restored Storage rows, ordinary API/S3 upserts create a new version and update ownership/metadata. Recovering a proven local byte-for-byte copy while retaining the restored row requires the pinned official file backend's tenant/bucket/key/version layout and metadata xattrs. Use an independently reviewed operator helper under an exclusive candidate lock, reject existing mismatched bytes, and verify the source hashes, API download hashes and full Storage row fingerprints. A generic filesystem copy into the storage root is insufficient. The current six-object recovery is partial and does not authorize activation.
