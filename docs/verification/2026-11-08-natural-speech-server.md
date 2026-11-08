# Source-bound natural narration — server verification

Date: 2026-11-08. Scope: server provider routing and the existing authenticated audio lifecycle. Native playback, physical-device capture, release and production acceptance are separate checks.

## Contract

- `capabilities.naturalVoices` advertises configured choices as `{id,label,provider,model}`. Stable IDs are `natural-auto`, `natural-qwen`, `natural-minimax`, and `natural-elevenlabs`. Configured IDs also appear in `voices`; existing Gemini IDs and saved default narrator/guide/questioner values keep their behavior.
- `createNaturalSpeechProvider` retains `synthesize({turns,signal})`. Gemini turns delegate to the existing provider. A natural call accepts one exact source turn; no dialogue casting, client narration script, or arbitrary AI-response text is accepted for natural voices.
- Automatic routing selects Qwen, MiniMax, then ElevenLabs for predominantly Chinese text; ElevenLabs, Qwen, then MiniMax for other text. This is a configured availability policy, not a listening-quality ranking. Provider failures do not trigger an automatic paid retry.
- Every natural clip has `provider`, `model`, `providerVoice`, and `configFingerprint`. The cache identity includes the selected provider, actual model, configured provider voice, endpoint, output encoding and language configuration. Account/book scope, selected text, variant and language remain part of the existing key.
- New ready audio carries `sha256`, the SHA-256 of raw bytes, alongside the historical `checksum`. Cache reuse copies both. Native must verify `bytes` and `sha256`; historical `checksum` hashes the legacy Buffer JSON representation and is retained for compatibility.
- The existing prepare/session/status/clip/cancel endpoints remain the only HTTP generation lifecycle. Cancellation before create uses the original idempotency key; cancellation after submission aborts the provider transport and prevents late publication. Source and owner authorization are checked through the existing service and routes.
- `nativePlainText:true` requires explicit selection `parts`. It rejects chapter expansion, dialogue/AI modes and top-level raw text. The server derives the text from the owned original or chosen translation. For the original side (the legacy `language:'en'` source selector), it renders CommonMark before applying the exact UTF-16 offsets. Translations remain unchanged. Rendered originals carry `textRepresentation:'native-plain-v1'`; `sourceHash` still hashes the unchanged original source.
- The server mirrors basic native CommonMark text, line breaks, list prefixes, code, links, images and separators. Native GFM tables/extensions, retained-source layouts and cross-passage references may differ. Native must compare the entire prepared text to its utterance and stop on any mismatch. Source offsets are never claimed to align rendered characters with raw Markdown.
- Export/import preserves natural provider metadata and source identity, validates/recomputes the raw digest, and changes the owner-scoped cache key on migration. Restoring a backup does not synthesize audio. Completed natural audio sessions remain recoverable. A backup containing unsupported natural role preferences is rejected before any write; supported role preferences must be restored separately.

## Official wire contracts

- [ElevenLabs Text to Dialogue WebSocket](https://elevenlabs.io/docs/api-reference/text-to-dialogue/ttd-websocket): v4 Turbo uses the dialogue WebSocket, first-message voice registration/authentication, incremental `inputs`, `close_socket`, and final completion. The natural default is `eleven_v4_turbo`; the experimental HTTP dialogue adapter keeps its existing `eleven_v3` default.
- [Alibaba Qwen-TTS API](https://help.aliyun.com/zh/model-studio/qwen-tts-api): `qwen3-tts-flash`, nested `input.text/voice/language_type`, and WAV fetched from `output.audio.url`. Download hosts are restricted to provider OSS domains and redirects are refused.
- [MiniMax synchronous TTS](https://platform.minimax.io/docs/api-reference/speech-t2a-http): `speech-2.8-hd`, nested `voice_setting`, non-streaming hex MP3 response. A group ID is not required by this API.

Natural model and voice overrides are server environment variables documented in `.env.example`. No provider credential, audio access URL, private source or generated binary belongs in Git.

## Real bounded provider evidence

Used the existing local environment only in process memory. No key was copied or printed. Exactly one synthesis call per provider, 405 UTF-16 characters total, with no paid retry:

| Provider | Actual model / voice | Source | Output | Full decode |
| --- | --- | --- | --- | --- |
| Qwen | `qwen3-tts-flash` / `Cherry` | Newly written Chinese demo, 63 characters | PCM WAV, 24 kHz mono, 602,924 bytes, 12.56 s | Passed |
| MiniMax | `speech-2.8-hd` / `Chinese (Mandarin)_Warm_Bestie` | Alice chapter 1, public domain, 171 characters | MP3, 24 kHz mono, 164,724 bytes, 10.20 s | Passed |
| ElevenLabs | `eleven_v4_turbo` / public George voice `JBFqnCBsd6RMkjVDRZzb` | Same Alice excerpt, 171 characters | MP3, 44.1 kHz mono, 164,301 bytes, 10.266063 s | Passed |

Ignored local evidence directory: `output/verification/2026-11-08-natural-speech/`. Audio files: `qwen-zh.wav`, `minimax-en.mp3`, `elevenlabs-en.mp3`. Sanitized provider receipts include exact text, actual selected configuration, byte count and raw digest. `decode-receipt.json` records ffprobe and complete ffmpeg decode results.

The first model-list query encountered a local networking timeout. A subsequent read-only model-list request returned HTTP 401. The authorized v4 Turbo synthesis nevertheless succeeded on its documented WebSocket; model-list permission and synthesis access are therefore recorded separately. These samples prove generated and decodable provider audio. This server worker did not assess subjective listening quality or native playback.

## Automated validation

New source and routing tests were observed failing before implementation: raw Markdown was returned instead of rendered text, unsupported native scopes were accepted, natural IDs were rejected, and no raw byte digest/provider metadata existed. Additional observed regressions covered natural backup refusal, invalid provider bodies and malformed voice input. Tests then passed after the corresponding changes.

Final server regression run: `node --test tests/audio-*.test.mjs tests/narration-*.test.mjs tests/natural-speech-*.test.mjs` passed **295/295**, with zero skipped, cancelled or failed tests (10.947865667 seconds). `git diff --check` and syntax checks for the modified server entry points also passed. The command includes all `audio-*`, `narration-*`, and `natural-speech-*` test files. It covers Gemini compatibility, durable workers, owner/source/version fences, cancellation before creation and after submission, cache configuration changes, native Markdown selections, HTTP authorization, raw-byte identity, and export/import. Complete repository tests, native/build checks and release results are owned by the coordinating agent and are recorded separately in the delivery record.

Web role preferences and previews remain Gemini-only. Natural role preferences are rejected before save or restore; completed natural audio sessions remain exportable and recoverable. The final expanded audio and locale regression run passed 384/384.
