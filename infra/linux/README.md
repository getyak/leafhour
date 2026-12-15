# Linux production host

This entry runs the existing hosted production domain services in a long-lived Node process. It preserves Supabase Auth, database and private Storage; it does not import private books into the installation. The separate Mac API/Agent trial remains a different topology.

The Singapore target is reached through the owner's existing `macbook` → `smile-vps` SSH references. Its login key stays on the MacBook. The host uses Debian 13/x86_64. Preserve its existing public 443 service; Leafhour uses a dedicated Cloudflare Tunnel to a loopback Caddy listener.

| Component | Location / boundary |
| --- | --- |
| Immutable software releases | `/opt/leafhour/releases/<full-source-commit>` |
| Active release pointer | `/opt/leafhour/current` |
| Verified Node | `/opt/leafhour/runtime/node-v22.23.3-linux-x64` |
| Hosted API and background tasks | `leafhour-hosted.service`, user `leafhour`, `127.0.0.1:18331` |
| Public-file front door | `leafhour-web.service`, user `leafhour-web`, `127.0.0.1:18330` |
| Dedicated tunnel | `leafhour-tunnel.service`, user `leafhour-tunnel`; no new inbound listener |
| Production environment | `/etc/leafhour/production.env`, root-owned, group `leafhour`, mode `0640` |
| Non-secret release identity / candidate mode | `/etc/leafhour/release.env` |
| Private work/cache | `/var/lib/leafhour`, owned by the application user, mode `0700` |
| Operator release state | `/opt/leafhour/state` (root only) |

Web and tunnel users must not read application credentials. The application cannot write its executable, unit files, release identity, production environment or active-release pointer. The unit files suppress raw application output; inspect health/status and explicitly bounded diagnostics instead of turning on request/body/credential logging. No public path serves a source checkout or `/etc`/`/var/lib`.

## Optional YouTube captions

Hosted instances can set `LEAFHOUR_YT_DLP` to the absolute path of a trusted, operator-managed [yt-dlp](https://github.com/yt-dlp/yt-dlp) executable (tested with 2026.08.19). Keep it outside the writable data directory and make it executable by the application user. Local-only mode also looks for `yt-dlp` on PATH. Leafhour does not install or update the executable. Without it readers can still supply their own transcripts or subtitle files.

A video preview requests public metadata and a thumbnail for a single video. The channel ID also lets the reader subscribe without importing. Channel handles use a metadata-only lookup with zero playlist entries. Direct channel IDs and RSS or Atom links work without the extractor. Confirming a track retrieves WebVTT and stores a private, timestamped reading copy. The extractor runs without account cookies, plugins or remote components. No audio or video is downloaded. YouTube may withhold captions or throttle requests from hosting providers. Check preview and import from the actual host before enabling it for readers. Do not configure cookies or proxy credentials.

## Configure Google WaveNet book audio

Set these values in the private hosted process environment. Apply them to the API
and Agent environments as well when using the separate executor topology. Only
the process that synthesizes needs access to the credential file.

```dotenv
READER_BOOK_AUDIO_PROVIDER=google-wavenet
READER_GOOGLE_TTS_PROJECT=your-google-cloud-project
GOOGLE_APPLICATION_CREDENTIALS=/etc/leafhour/google-tts-credentials.json
READER_GOOGLE_WAVENET_VOICES='{"vi":"vi-VN-Wavenet-A","en-GB":"en-GB-Wavenet-F"}'
```

Enable Cloud Text-to-Speech on the billing project and configure Application
Default Credentials with permission to use it. The file value is optional where
the runtime already has ADC. With systemd, keep any credential file outside the
release tree and readable only by the service identity and administrators.
Check the project and identity with a read-only Google voice-list request before
cutover. After activation, request a short bounded Vietnamese passage using the
designated test account. Verify the saved manifest reports `google-wavenet`,
`wavenet`, and the expected Vietnamese voice. Replaying the same request
must reuse the existing audio and make no new synthesis call.

The optional JSON map overrides a locale or language. Locale keys are matched
first. Defaults cover Vietnamese, English, Mandarin, Japanese, Korean, French,
German and Spanish. Use exact WaveNet voice names from Google's voice list.
Changing a voice creates a distinct server audio edition for that language.
Previously saved editions remain readable by their existing manifest and clip
IDs while their source remains valid. New preparation uses the current settings.
An ambiguous provider submission remains on its original receipt. Operators
can use the existing explicit, single-clip retry flow after checking the risk of
a duplicate charge.

Use `READER_BOOK_AUDIO_PROVIDER=elevenlabs` to select the previous standard
generator with its existing model and voice settings. The same choice is the
default for environments that omit the variable. This setting applies to the
standard book edition pipeline. Other voice choices use their existing settings.

## Configure mainland China Seed TTS 3.0

Set `READER_BOOK_AUDIO_PROVIDER=volcengine-seed-tts-3.0` in the hosted process
environment. Store the project's Doubao Speech API key in
`LEAFHOUR_VOLCENGINE_SPEECH_API_KEY`. The optional
`LEAFHOUR_VOLCENGINE_SPEECH_VOICE` selects the same preset voice for Chinese,
English and mixed text. The provider sends text to the mainland China endpoint.
Users must agree to the updated speech disclosure before new synthesis.

With split API and Agent services, put the provider and optional voice settings
in both runtimes. Set the key only in Agent. Enable the `book-speech` and
`speech` capabilities on the existing authenticated connection. Validate
new sample manifests, cancellation, cache reuse and usage receipts before
selecting the provider in production.

## Candidate and cutover

Build and validate on the owner's Mac, then upload checked source and browser artifacts. The VPS only runs the backend and Web front door; it is not a CI/build host. Use `LEAFHOUR_SOURCE_COMMIT=<full-commit>` and require the export's `release-source.json` and module manifest to agree with that verified source. Keep native runtime dependencies compatible with Linux x64: never upload Darwin native bindings. This migration keeps the unchanged dependency lock and reuses the already verified Linux dependency tree from the read-only candidate. A later dependency change needs a separately prepared and validated Linux runtime package. Verify the authorized source-delivery gate before activation. The hosted entry and service definitions are exact committed inputs; do not deploy an arbitrary dirty checkout.

Set `LEAFHOUR_CANDIDATE_READONLY=1` in the root-owned release environment before starting a candidate. Health returns `candidateReadOnly: true`. Only the finite SSR and session-identity routes are admitted; ingestion/audio status reads can resume tasks and are blocked. Do not infer execution pause from DNS alone. Verify the public-file build, MIME types, exact source identity and session identity through the loopback front door. Library and book reads can repair deferred import handoffs, so all those routes stay blocked until activation; verify actual library continuity after cutover. Use the existing canonical Host header, without weakening Origin checks.

Before activation, record current DNS records, source, service status, outstanding work/uncertain receipts and a rollback release. Drain the old executor. Keep the previous automatic publisher disabled and preserve its database/witness; do not initialize a new copy, push `production` or submit a Vercel deployment as a shortcut. Update only the owned Web DNS records after the new runtime is ready. Preserve all mail and domain-verification records.

Activation changes the root-owned release environment to `LEAFHOUR_CANDIDATE_READONLY=0` and starts the verified runtime. Domain task CAS/leases and provider uncertainty checks remain authoritative; a stopped process does not prove an external call was never submitted. Do not re-create or retry uncertain jobs during migration.

## Updates and rollback

The default production target after accepted cutover is this VPS, for both Web and iOS requests to `https://leafhour.com`. A backend-only change at that same origin does not require an iOS archive. Any actual native update still uses the repository's semantic version, independent build reservation and Apple receipt rules.

The cutover was accepted on 2026-11-13 at source `b49f8a3f530a3a422e07769127a62a0d76d1e168`; the three service units are enabled at boot. Its real Mac checks and independent review were the owner's explicitly approved gate, while budget-blocked GitHub receipts remain unsuccessful. Later documentation commits do not imply another runtime activation.

The old Vercel project now retains static/SSR recovery pages while its API and mutation routes are denied by the dedicated Leafhour retirement rule, including the four OAuth/MCP rewrite aliases. Do not remove that rule casually: restoring the old executor first requires freezing/draining the VPS and reconciling uncertain receipts. Restore only the saved DNS records and exact owned retirement rule in a coordinated fallback; never roll back Supabase data. The earlier read-only candidate with the absolute data-key prefix must never be activated as a fallback.

Cloudflare's canonical-host configuration exempts `/api`, `/api/*`, `/.well-known/*`, `/healthz`, `/version` and `/release.json` from Browser Integrity Check, so API clients need not impersonate a browser. Keep the expression scoped to `leafhour.com` and preserve application authentication, account isolation and site protections. DNS rollback is the saved root/www A record, `216.198.79.1`, DNS-only; mail records are outside this operation.

For each subsequent update:

1. Deliver the change through the authorized PR, review, validation and merge gates. Freeze the full main commit. Build and check browser artifacts on the Mac, then export only checked software plus exact Linux hosting inputs. Prepare architecture-compatible runtime dependencies separately; do not copy Mac native bindings to the VPS.
2. Use one operator session and an exclusive `/opt/leafhour/state/publish.lock`. Inspect the durable deployment record before mutating services; unresolved `switching`/`failed` state requires reconciliation. Normal activations must be at least 3,600 seconds apart. This manual procedure does not enable another automatic publisher.
3. Place and hash the complete new release before changing `current`; keep the previous complete release. Record the old/new source, CI proof, timestamps and `switching` phase before stopping the old runtime. Stop new work and drain/cancel using the existing domain contracts; retain uncertain dispatch receipts.
4. Atomically replace the root-owned `current` symlink and matching release identity, restart only the Leafhour application and Web units, then read back loopback and external HTTPS source/health, login/library and affected capabilities. Record `active` only after actual verification. Do not clear user caches, sessions, drafts or private data.
5. On failure, preserve the failed phase and evidence. Restore the previous compatible application pointer/identity and proxy/DNS route as appropriate; restart only owned units and verify actual results. Never revert the shared database or private objects as an application rollback.

The Mac update channel stores its verified release record in `/var/lib/leafhour/data/macos-release.json`. The official Mac publisher serializes promotions with `macos-release.lock` and replaces the record atomically. The public download redirect and legacy `/release.json` read the same record. The Web source commit still comes from the built Web manifest. Once this reader is deployed, publishing a Mac release changes the channel without a Web deployment or service restart.

Useful read-only commands on the target:

```sh
systemctl status leafhour-hosted leafhour-web leafhour-tunnel --no-pager
curl -fsS http://127.0.0.1:18331/healthz
curl -fsS -H 'Host: leafhour.com' http://127.0.0.1:18330/version
```

Do not paste environment values, cookies, tunnel tokens or model-provider credentials into a ticket. Keep encrypted backup/recovery references outside source. The migration does not replace Supabase's backup policy or claim that a restore drill/physical-device test occurred merely because an HTTP probe passed.
