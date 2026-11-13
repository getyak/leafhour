# Branch consolidation and Singapore deployment

Date: 2026-11-12. This record distinguishes source delivery, host preparation, public cutover and client acceptance. Production evidence is appended only after each action is observed.

## Source audit

The clean primary checkout was fast-forwarded to `1fbb14ca2ab311cf73d6b9e6139ad1e63d188cca`. At that inspection, its HEAD matched `origin/main`; all 414 PR records were inspected and no PR was open. All 165 local branch references and all registered worktrees were inventoried before updating files. Fetch/prune removed remote references whose branches had already been deleted.

Independent read-only review found no confirmed missing current implementation in the non-ancestor remote branches or the non-archived dirty worktrees:

| Reference | Disposition |
| --- | --- |
| Book introduction / PR #108 | Delivered; keep newer account isolation and cancellation behavior on main |
| Homepage example / PR #229 | Squash merged; main has newer language and source handling |
| OCR evaluation / closed PR #211 | Superseded by #208; do not restore the old tool's duplicate-submission behavior |
| Two GET-328 seven-once snapshots | All 12 changed files in the newer snapshot exactly match main; the other snapshot is older |
| Deployment glob / closed PR #222 | Superseded by #221 |
| Audio release baseline / closed PR #386 | Superseded by #385; do not revert current release metadata |
| Duo reader / closed PR #273 | Explicitly retained, unmerged historical design; its chapter-wide automatic translation differs from today's bounded, explicitly enabled reading contract |

Four dirty non-archived checkout groups contain previously delivered code or local QA settings. The listening checkout mostly reproduces merged #364; its remaining test difference removes stronger scrolling checks. Its local PosixSpawn scheme is a machine-specific runner setting. The GET-276 comparison implementation and fixtures already match main; later main adds additional release-classification checks. Both native continuity-test copies match main exactly. These checkouts were preserved, not overwritten or force-pushed.

The local no-PR Pi histories were checked against corresponding merged PR heads. The portable GET-439 fixture matches main across all 33 changed paths; its linker fix is present in the current project. Private recovery ancestors, archived drafts and unique old reports remain local. No `ours` merge was used to manufacture ancestry or claim delivery of abandoned features.

The repository currently reports **PRIVATE** through authenticated GitHub inspection, despite older project documents describing it as public. This migration does not change repository visibility. Deployment source is exported from the clean checked-out commit using the existing software allowlist, without Git history, private runtime data or local credentials.

## Target and runtime choice

The existing SSH reference was found on the owner's MacBook: the `smile-vps` alias uses its existing dedicated key. Operations use that SSH route without copying the private key. The host reports Debian 13, x86_64, four CPUs, about 5.8 GiB RAM and about 64 GiB available disk. Its public IP is independently reported in Singapore. The existing x-ui/xray listener on public 443 is preserved.

The first migration retains the current production composition: `createPortal` with hosted authentication, domain storage and its existing background-task services. Web and API remain same-origin. The Mac's separate API/Agent trial does not implement all newer hosted voice paths and is not substituted for production in this migration. Supabase Auth, database, private originals and generated assets keep their existing identities and locations.

A dedicated Linux user runs the hosted runtime on loopback; a separate user runs the loopback Caddy front door. A dedicated Cloudflare Tunnel reaches that front door without replacing the existing public 443 service. Existing production provider configuration is recovered into protected files outside the checkout; no credential values enter this record, the PR or the runtime artifact.

## Local verification and review

- Baseline CI-selection and iOS release-classification checks: 92 passed, zero failed.
- Initial hosted-entry test failed because the new module did not yet exist. First implementation verification then encountered missing dependencies in the primary checkout; the task reused the existing target-compatible service dependency tree instead of installing another large Mac dependency tree.
- Five hosted network/format/shutdown checks passed after implementation. Independent review identified a JSON-only response bug; the new CSS/MCP identity regression failed before the fix and passed afterward.
- The next regression set reproduced missing candidate restrictions, retry hints and audio shutdown, plus the not-yet-added Linux-only iOS classification. After the fixes, 94 checks passed, zero failed/skipped. These use isolated data, loopback HTTP and an injected synthetic portal; they do not establish real-account or production acceptance.
- The final source classifier exempts six exact hosting paths and one reviewed Web-builder blob pair from iOS binary publication. Unknown neighbors, mismatched baselines, renames and mixed native changes remain release-relevant. The iOS archive/signing/upload graph does not consume the hosting paths; the builder pair only adds a browser audio module to the Web copy list.

## Preparation status

The official Node 22.23.3 Linux x64 archive was downloaded on the target and checked against its release SHA-256 list. Base tools were installed without restarting existing services. A dedicated tunnel identity was created in the verified Leafhour Cloudflare account; DNS has not yet been switched by this preparation record.

An initial anonymous Git clone was rejected because the repository is private. A full-source streaming attempt was stopped in favor of the checked software export; incomplete transfer directories are not releases. The checked 1,708-file software export was subsequently transferred successfully. No application is installed from an incomplete directory.

Linear's connector returned unavailable and its native app displayed a network error. No issue creation, status/label update or Done readback is claimed. Related existing publishing work: [GET-314](https://linear.app/getyak/issue/GET-314). The SSH access question was resolved autonomously through the existing MacBook reference.

Public DNS/HTTPS cutover, actual hosted account/library verification, retained session behavior, provider calls, iOS backend reachability and physical TestFlight acceptance remain separate pending steps at this record's preparation point. No new iOS archive is required solely to preserve the existing `https://leafhour.com` backend origin.

## Current CI budget block

The latest main run [43180291797](https://github.com/getyak/leafhour/actions/runs/43180291797) and preceding main run 43147443280 failed before allocating a runner. GitHub check annotations explicitly state that an Actions budget prevents further use. The planning job has no executed steps and dependent checks are skipped. This is not a passing CI result or a source-test failure. The migration does not post replacement success checks or bypass this gate.

The final affected local set passed 175 checks, with zero failures or skips. The Debian target independently completed dependency installation and module build, checksum-verified cloudflared 2026.11.0, validated the Caddy configuration and validated the three Leafhour systemd units. The systemd verifier also emitted an existing unrelated raft service warning; that service was not changed. Actual service startup, public cutover and device acceptance remain separate evidence.


## Read-only candidate and isolated CI preparation

The committed migration candidate `68e75d8353f064fd3979140fe0219b3c5cd3626d` started successfully on the VPS. The hosted API, Caddy front door and dedicated Cloudflare Tunnel are active. Loopback health reports the exact source and `candidateReadOnly: true`; SSR and public assets return their expected MIME types, private-file probes return 404, and library/ingestion reads remain blocked with 503. The tunnel readiness endpoint returns 200. These observations do not constitute public production cutover.

A fresh login to the existing production origin used the designated account's Keychain credential without printing or saving its password. The candidate accepted that same opaque session and returned the same account identity, with local accounts disabled. No book was imported or copied. A metadata-only queue inventory found no active ingestion lease, no queued ingestion/book-audio/execution jobs, and no active translation reservation at the observation time. The separate Mac trial reported no inflight, queued or reconciliation-required execution jobs. All of these checks must be repeated at the actual drain boundary.

The owner explicitly chose to keep the repository private and prepare isolated self-hosted CI instead of changing visibility or bypassing failed checks. Linux capability preflight exercised the original native PostgreSQL and checksum-pinned Lambda reader/PDF commands inside the final restricted filesystem, PID and network namespaces. The reader and PDF checks completed with zero model requests. These capability checks do not replace a successful GitHub CI run for the final commit.

The initial Linux CI dependency installation unexpectedly upgraded 33 existing base packages in the same completed apt transaction. Private package/version receipts are retained. Existing service processes and the candidate remained active in the post-install readback; this does not establish an unrecorded pre-install PID comparison. Subsequent provisioning pins installed package versions and refuses an existing PostgreSQL cluster/service before changing package policy. No shared package downgrade, service restart or host reboot is used as cleanup. A subsequent full-process mapping audit found twelve pre-existing system/SSH processes still mapping deleted old libraries. They have not been forcibly restarted; a separate controlled maintenance window is required to load the upgraded libraries. Absence of a reboot-required marker does not prove that refresh is unnecessary.

At this historical preparation point, a dedicated macOS VM download was attempted under the current host user without host administrator credentials. The later correction below ends that approach: no VM was created or booted. Native CI did not pass in that environment. Production DNS, the legacy Vercel deployment and the disabled hourly publisher state remained unchanged.


## Owner's corrected build/runtime boundary (2026-11-13)

The owner clarified that testing, compilation and uploads belong on the Mac; the Singapore VPS is for backend and Web runtime services. The experimental Linux CI runner, network helper/namespace and automatic rearm controller were stopped. The temporary VM download relay/tunnel, SSH agent/socket/forwarders and temporary capabilities were removed. No VM was created or booted. Production candidate service identities/PIDs remained unchanged and DNS was not switched.

The abandoned CI implementation, uncommitted fixes, checksums, partial public-image cache and operational receipts are retained outside the deliverable source tree. The PR removes that CI infrastructure and restores the original workflow. No cancelled or failed run is reported as successful. The current GitHub budget and artifact-storage limits remain recorded separately from local test results.

The last trusted Apple receipt was independently downloaded with its GitHub artifact SHA verified: iOS 0.7.2 (163), source `53a1d8f85b73394661174624648ccfe922ffd897`, upload COMPLETE and processing VALID. Its native `apps/ios` tree matches this migration exactly (`6b4d546533720f612c833e9e969a2c61c721c54d`). The client retains `https://leafhour.com`; the backend migration does not require a new archive or reuse build 163. This receipt does not substitute for a fresh physical-device test after cutover.

## Mac validation after the correction (2026-11-13)

The clean detached Mac check was bound to `a92adc5840598de086d71ea242cd6cddca9fa7db`. Actual pinned Vale/textlint, frozen copy exports, copy lint and planted violation canaries passed. The complete Node run reported 5,894 passed, two failed and five skipped. Both failures and two skips came from unavailable native PostgreSQL. An isolated PostgreSQL 17.12 was then compiled on the Mac from its checksum-verified official source; all four affected PostgreSQL test files passed on the real engine: 14 passed, zero failed/skipped. The previous complete run was not silently relabeled as a clean rerun. Its remaining three skips concern platform-specific browser/font behavior and a Linux-only runtime check.

Mac reader-runtime, Web and module builds, public-file checks, the software release allowlist and release-provenance checks completed. The traced runtime contains 934 files with no copy-lint tooling. The portable Web manifest contains 803 files and no native libraries. The unchanged dependency lock matches the previously verified Linux dependency tree; Darwin `node_modules` and the Mac reader runtime will not be uploaded to Linux.

Independent review found no remaining P0/P1/P2. The current classifier was exercised against all 66 actual source differences from the trusted Apple source and returned `releaseRelevant: false`; adversarial unknown/baseline/rename/native combinations still require a release. This establishes input equivalence, not a new Apple upload or simulator/device acceptance.

A fresh candidate session probe returned the same designated production account and the same authentication, translation, OCR and upload capability flags as the existing production origin. Local accounts remain disabled. Billing is still disabled/statistics-only. Capability flags do not prove a new paid provider generation. No production book or private object was migrated.

The Linear connector became available again. This migration is tracked separately in [GET-522](https://linear.app/getyak/issue/GET-522/move-leafhour-production-to-the-singapore-vps), linked to [PR #415](https://github.com/getyak/leafhour/pull/415); GET-314 remains the separate disabled hourly-publisher work. The owner then explicitly answered “yes, use local checks as the gate this time”: this migration may merge and deploy after actual Mac validation and review without waiting for budget-blocked Actions. The original Actions compute/artifact limits and failed/skipped receipts remain; no replacement success status is posted. This resolves the gate decision, not the still-separate merge, final main synchronization, public cutover or physical acceptance.

## Persistent namespace correction before activation

PR #415 merged as `4d58454e8066c22b011ef16cc3aa9f82b0d330d4`, and the clean primary main was fast-forwarded to that commit. The final Mac-built package was prepared without switching production. A further independent drain review found that `createPortal`'s `dataDir` also becomes part of durable document keys. Passing the absolute Linux work directory would use a different namespace from the established Vercel `hosted/library/...` keys. The read-only candidate's session-identity proof did not establish library continuity; activation remained blocked.

The follow-up restores the exact `hosted` logical namespace while retaining the absolute private work directory and writable per-service `TMPDIR`. A real-composition regression first reproduced an empty shelf under the wrong prefix. It now crosses the old Vercel handler and VPS entry through the same isolated store, retaining a private synthetic book, note, reading position, conversation, profile and UI preference. It verifies literal old keys, reverse preference writes, two absolute work directories and a read-only working directory without model generation. The affected hosted regression set passed 39/39. Independent review confirmed this P1 closed with no remaining P0/P1/P2. Actual public activation and account/library acceptance still follow separately.
