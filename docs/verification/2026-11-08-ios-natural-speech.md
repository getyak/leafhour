# Native natural speech and voice capture verification

Date: 2026-11-08. This records local implementation and acceptance before PR publication. GitHub merge, hosted publication, TestFlight and physical-device acceptance require their own receipts.

## Implemented behavior

Synchronized books offer configured Qwen, MiniMax and ElevenLabs natural voices in the existing native player; automatic routing uses the actual source text. Installed system voices remain available for offline use. Server prepare/session/clip/cancel, source identity, owner isolation, generation reservations and audio export are reused. Native validates exact prepared words, source ranges and raw-byte SHA-256 before playback. One native window is bounded to 1,000 UTF-16 units. The reader does not upload a device-local original merely to enable listening.

Pause retains downloaded audio and its actual output position, cancels unfinished generation, waits for cancellation acknowledgement before a replacement request, and avoids queuing downloaded ranges twice. Native cloud playback reports actual clip boundaries, without proportional or invented word timing. Provider/source errors keep the position and offer installed system speech. CommonMark mismatches stop before generation. Existing hosted limits of 20 generations/account/hour and 100/day remain in effect.

Held input now provides a real, throttled microphone level, user/app-language recognition selection, bounded explicit book/chapter vocabulary and a per-capture finalization owner. Original audio and genuine user wording remain separate from AI answers. Missing final callbacks retain the 3-second fallback; cancelling releases finalization promptly without dropping a later recording's state.

## Executed checks

| Check | Actual result |
| --- | --- |
| Provider calls | Qwen Chinese, MiniMax English and ElevenLabs v4 Turbo English each generated a small real sample; all decoded completely. See the [server record](2026-11-08-natural-speech-server.md). |
| Real-account source-bound HTTP session | Authenticated `test@cubxxw.com` against the canonical live backend, read back its actual identity, then used that identity with a local authentication proxy that reverified the canonical session. The current local HTTP prepare/session/status/clip lifecycle generated one exact 171-character public-domain Alice selection with `eleven_v4_turbo`. The returned clip was ready, 244,968 bytes, with matching raw SHA-256. The temporary authentication session was revoked. No device-local/private book was substituted. |
| Native SDK build | Xcode 26.4, iOS 17 minimum, arm64 Simulator app build and build-for-testing succeeded. A separate standard Simulator-signing build embedded the required local keychain metadata; no Apple publishing identity was used. |
| Native playback and interaction tests | 51 selected AppTests passed, zero failures/skips, in 22.869 seconds. Included actual generated Qwen WAV and Eleven v4 Turbo MP3 through the new native audio engine, real played-output callbacks, pause, 1.25× resume and finish; cancellation during preparation; UTF-16 windows, decoded-entity continuation, trailing-whitespace completion; 40 existing reader interaction cases; four capture-controller regressions. A separate actual two-clip pause/resume case then passed (1/1, 12.157 seconds), confirming that replayed cache deliveries do not queue the first clip twice. Actual provider audio was supplied by an opt-in immutable test loader for the native playback checks. |
| Core tests | Full Core suite: 443 cases, two explicitly unavailable local-source fixtures skipped, zero failures. Focused source/hash/cancellation/recognition/finalization run: 17/17 passed. |
| Server compatibility | Final expanded audio, narration, natural speech and audio-locale suite: 384/384 passed. Includes role-preference compatibility, cache identities, cancelled request tombstones, exports/restores and owner/source/version checks. |
| Whole repository run | Initial Node 26 run: 5,211 cases, 5,186 passed, 11 failed, 14 skipped. Failures exposed Node 26 permission/output differences, reuse of a dependency symlink and missing new modules in the release allowlist. The allowlist was corrected. The affected startup, PDF packaging, runtime, financial-contract and release files then ran under the CI's Node 22 major with an independent clone of existing dependencies: 24 cases, 23 passed, one native-PostgreSQL integration skipped, zero failures. This is an isolated recheck, not a second full-suite pass. |
| Web build and product copy | Hosted web build succeeded. Copy export and the actual pinned Vale 3.24.0/textlint 15.8.0 checks passed with zero new T1 errors and zero stale bindings; existing documented debt/warnings remain visible. |
| Account-backed installed app | Registered `org.leafhour.local` Simulator build was prepared and pinned to the reviewed `https://leafhour.com` origin. Both fresh server identity verification and native UI identity verification succeeded for the designated test account; its existing app session was reused. |

Independent read-only review identified the old system-only privacy footer, pause-time generation, non-bijective Markdown continuation, trailing blank continuation and unsupported web-role voice exposure. Each was corrected; dedicated server and native regressions cover the resulting behavior. Provider model metadata now reads the actual server `model` field.

Local logs and `.xcresult` bundles remain outside Git under the task's temporary artifact directory. Real audio, sanitized receipts and the owner-scoped local acceptance runtime remain in ignored `output/verification/2026-11-08-natural-speech/`. Four real synthesis calls were made in total: the three comparison samples (405 UTF-16 units) and the source-bound account session (171), totaling 576 units. No subscription, CI plan or platform quota was increased.

## Remaining acceptance

After manual Mac unlock, the actual account-backed Alice reading/listening screens and the microphone-preparation panel were inspected. The Apple Speech authorization sheet was observed and allowed for the user-approved bounded test. The simulator was subsequently switched to another application, so live transcription was stopped without claiming a successful transcript. Physical microphone, Bluetooth route, lock-screen hardware and long-session subjective voice acceptance remain separate. Existing generated samples are audible artifacts, not a claim that every book or voice is universally best. GFM/retained-source mismatches and the existing platform generation quota can require system speech.

The installed development app still uses the canonical hosted backend. Production natural voice availability depends on the same-version hosted release and its configured provider keys. This change does not bypass the production-only/hourly publishing contract, advance `production` directly, enable a disabled publisher, or upload to TestFlight.

## CI download recovery

The first two PR CI attempts stopped before application tests because the pinned Vale release URL returned HTTP 504. The installer now retains the original URL as its first choice and uses a bounded GitHub-official release-metadata/asset-API fallback for upstream unavailability. It verifies the exact version, asset metadata and fixed archive SHA-256 before extraction, without mirrors, new credentials or skipped checks. A complete 13,052,499-byte official Linux asset matched the existing pin; 15 installer and 78 real-tool copy checks passed locally.
