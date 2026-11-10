# Homepage listening — local implementation evidence

Date: 2026-11-10. This record concerns the local website implementation; it is not a claim that leafhour.com has deployed it.

The homepage retains its existing real Web/iOS screenshots and editorial hero. A real saved Alice paragraph replaces the former continuity illustration. The hero and listening links land directly on the recording card, with native controls before the transcript on small screens. Four book covers identify only the four previously verified complete English opening chapters; incomplete Walden is not labelled ready. FAQ and reading copy explain preparation/reuse and separately saved original/literal/interpretive text.

## Actual recording

The 298,047-byte MP3 was read from the previously authorized shared public asset and retained byte-for-byte. SHA-256: `d79288ebdd7b3265190fcfee4e9a252ac05d98dbeee3eaa07780b494bc6610a3`. Encoded-frame duration is 18.625306 seconds; FFprobe reads 18.599184 seconds and Chromium reads 18.56 seconds after MP3 decoder trimming. The caption rounds this to about 19 seconds. No speech generation was performed for this website task. The public source manifest contains only book/source/narration metadata and the exact transcript; account identity and provider request receipts are excluded.

## Executed browser checks

- Actual local production build; 1440×900, 768×1024 and 390×844 layouts have no horizontal document overflow.
- English, Simplified Chinese, Traditional Chinese and Japanese mobile pages retain the English transcript, localized audio label and four prepared-book labels.
- Real recording played through to `ended`, readyState 4, no media error. Keyboard Space started and paused playback. With scripts disabled through browser emulation, native playback still started successfully; normal script execution was restored afterwards.
- The cold public page made no observed sample-audio request before interaction. `preload="none"` and native controls remain in authored HTML. The public marketing shell does not load the private application controllers.
- Reduced-motion and system dark appearance were checked. All temporary browser emulation and viewport changes were restored. Browser console had no warnings or errors during the checks.
- A tool-session timeout occurred during an early combined audio/log observation. The recovered browser showed the real recording had finished normally; later separate keyboard/no-script checks succeeded. This was not counted as an application playback failure or as an executed network audit.

![Desktop local listening section](desktop-listening.jpg)

![Mobile local listening card](mobile-listening.jpg)

![Tablet dark appearance](tablet-night.jpg)

## Source and protocol verification

Native lifecycle test: meaningful RED (old system-voice controller did not pause native media), then GREEN. Initial anonymous self-hosted file test: RED 404, then GREEN after adding fixed public asset entries and audio MIME handling.

Independent review reproduced a missing byte-range response on the self-hosted route. The same reviewed requirement is described in [Apple's Safari media hosting guide](https://developer.apple.com/library/archive/documentation/AppleApplications/Reference/SafariWebContent/CreatingVideoforSafarioniPhone/CreatingVideoforSafarioniPhone.html). The follow-up uses one response helper in both the portal and local preview: GET single ranges return 206, unsatisfiable ranges return 416, HEAD retains a body-free complete response, and unsupported units/multipart or unverifiable If-Range fall back to complete 200 responses. Large numerals are clamped before conversion from BigInt. See [RFC 9110 sections 14.1–14.4](https://www.rfc-editor.org/rfc/rfc9110.html#name-range-requests).

The new range test observed RED and then passed. A real local-preview `bytes=0-1` request returned exactly 2 bytes, `206`, `Content-Range: bytes 0-1/298047`, `Accept-Ranges: bytes`, audio/mpeg and the original self-only CSP. Tests also bind the audio checksum, canonical current public book/version/chapter/passage, every locale's visible transcript and the original-passage destination. No physical iPhone Safari or production acceptance is claimed.

The website adds files to the public software export inventory and updates the local preview server. The exact paths `release-files.json`, `tools/preview-homepage.mjs` and `tools/check-public-build.mjs` are not read by the native archive/signing/upload/receipt graph. An independently reviewed exact-path classifier change prevents these host-only edits from requesting a new iOS archive. Native sources, version declarations, dependencies, archive/upload workflows and renames from those inputs still require release evaluation. The new test observed RED, then passed; the reviewer independently passed all 69 classifier tests, then 79 tests for the final public-asset/classifier increment with no findings. This task does not alter the already-uploaded 0.4.0 (137) identity or the upstream release declarations (0.4.1, subsequently 0.5.0).

## Editorial checks

The new Chinese website text contains 346 Han characters, shorter than the detector's minimum of 500. The detector explicitly declined numerical analysis, so the strings were reviewed sentence by sentence. Original quotations and book/voice/source names were preserved. The wording “audio will be re-prepared after an edit” was corrected to “audio needs re-preparation” to avoid implying a model request on every edit. UI labels and FAQ repetition serve separate navigation/help contexts. No invented cross-device position sync, complete-catalog readiness or fully translated book is claimed.

The existing copy export/lint corpus passes with the real pinned Vale 3.24.0 and textlint 15.8.0: zero new T1 errors, 353 retained documented debt alerts, 2,303 retained warnings and zero stale lint bindings. Canary checks pass. Source-context changes reopened eleven previously reviewed keys (44 locale bindings): five upload-dialog labels, four import-result messages and two first-chapter-preparation labels. Each consumer was inspected; the entire upload dialog and authenticated private API branch remain byte-identical to current main. The 44 unchanged value hashes were renewed with explicit superseding context-only review records in `copy-decisions.json`; all predecessor history was preserved. Fifteen unrelated historical keys (60 bindings) remain unknown. This agent review is not a claim of human review or private-application browser acceptance.

## Public asset boundary

The first packaging check correctly rejected the unregistered 298,047-byte MP3 under the existing 200 KiB general file limit. The final check pins this one public recording by exact path, byte count and SHA-256 in source code; it does not trust an editable manifest or raise the general size limit. Equal-length byte substitution, forged manifest checksums and even small extra recordings are rejected. The focused test first failed under the old gate, then passed with these provenance checks. The independent reviewer repeated the equal-length substitution and passed all 79 relevant tests.

## Delivery gate

The branch was synchronized first to public main `7489bdbfcdf50f3622b9162231a7a2a6cb793db2`, then to `609fa7953b99c2430ef6cfffff1a572b85a4377f`, retaining the unrelated GET-480 narration fixes and their 0.4.1 release declaration. While PR checks ran, main advanced to `d7383de84b0bf6c2d633ad11f0fd9a91ae8f79ed`; that GET-481 global-player update and its 0.5.0 declaration were merged into this branch without conflicts. After that sync, **353 affected tests passed, zero failed/skipped**, including homepage, platform, document, typography, copy, narration-provider, audio policy, release classification and macOS publishing checks. The final public-asset/classifier increment passed another **79 tests**, also independently reproduced.

The earlier complete serial test run executed 5,549 tests: 5,543 passed, five failed and one Linux-only test was skipped. Those failures exposed stale copy context, a superseded layout assertion, an 11px caption and two macOS fixtures temporarily below their 15 GiB free-space requirement. The source/context/assertion corrections and all five affected checks passed in the current 353-test run; disk space recovered without deleting user data. This earlier complete run is **not** labelled green. An even earlier run interrupted for the range review is also not counted as passing.

The final complete serial test run executed **5,552 tests: 5,549 passed, two failed, one Linux-only skip**. Both failures were the same macOS publication fixtures hitting the real less-than-15-GiB free-space protection; an isolated repeat encountered the same guard. This full local gate is not labelled green and the protection was not weakened. After the final main sync, **339 affected website/copy/audio/classifier tests and 47 iOS release tests passed**, zero failed/skipped. An earlier parallel focused attempt had the same two disk failures and omitted the pinned-tool test environment; the final serial run and these post-sync checks use the pinned tool environment.

The isolated reader-runtime build passed (934 files, 9.1 MB; no model requests), followed by the public Vercel build, pinned public-asset check, 1,679-file release inventory and release provenance verification; those final packaging checks also passed after syncing 609fa795. Final desktop/mobile/tablet screenshots were recaptured after the caption was raised to the existing 12px minimum. No extra provider synthesis was performed.

All six CI jobs, including `CI gate`, passed for the original homepage head `625bc6aee4cb34cdb4eea3f499906e33a07b5d20` in [run 42784790218](https://github.com/getyak/leafhour/actions/runs/42784790218). That is prior-head evidence. After the GET-481 integration, 386 current affected tests passed (zero failures/skips); the public build, pinned media gate, 1,679-file inventory and provenance checks passed, and copy export was unchanged. After integrating the newer main, the associated PR must pass its updated exact-source selected CI and `CI gate` before normal merge. Merge and production publication are tracked separately; no direct deployment or iOS rebuild is requested by this website task.
