# Voice transcription

Leafhour keeps the original recording. The server holds Doubao credentials. Audio is not combined with book text, private notes, chat history, images, or hotwords.

Set `DOUBAO_ASR_API_KEY` for the new Volcengine console, or both `DOUBAO_ASR_APP_ID` and `DOUBAO_ASR_ACCESS_TOKEN` for the legacy console. When both modes are configured the API key takes priority. A Secret Key is not used. Empty or incomplete credentials leave the capability unavailable. The application must have streaming ASR 2.0 enabled in the Volcengine console for `volc.seedasr.sauc.duration`; a valid credential alone does not grant that resource. Service activation and provider charges remain an operator decision. A resource permission failure must not silently select ASR 1.0 or a different model.

Both adapters use Doubao ASR 2.0 resource `volc.seedasr.sauc.duration`. They omit `audio.language` for automatic Chinese and English recognition and disable semantic rewriting (`enable_ddc:false`) and number normalization (`enable_itn:false`). Binary messages use big-endian lengths, gzip payloads and the final-package flag. Error text, recognized words and credentials are not logged.

## Live iPhone transcription

An active microphone recording sends short PCM chunks before the message is sent only when the account has both the existing transcription grant and the separate live transcription grant. Use `GET /api/account/live-voice-privacy` to read `{revision:"2026-11-25-live-voice-v1",allowed,stateVersion}` and `POST` with the same fields and the fetched version to record the account's choice. Live and legacy settings share the same version, and stale changes return HTTP 409. Existing transcription consent does not enable live transcription. Turning off either grant stops active streams, and turning the legacy grant back on still requires a new live choice.

The relay uses Doubao's [bidirectional realtime endpoint](https://docs.volcengine.com/docs/doubao-voice/bidirectional-streaming-automatic-speech-recognition-websocket?lang=zh), `bigmodel_async`. It returns the latest full recognition result in the spoken language, and later results can revise interim wording.

- `POST /api/library/voice-transcription-live` with an empty JSON object reserves an ID. This step does not start the provider. With legacy consent only, it returns HTTP 412 before accepting audio.
- `POST /api/library/voice-transcription-live/:id/chunk` accepts `{audio,final}`. Audio is canonical base64 mono 16 kHz signed 16-bit little-endian PCM, up to 32,000 bytes per request and 3,040,000 bytes per recording. Send successive requests in order. The final request may have empty audio. The response contains `{text,final,provider,model}`; interim text may still be empty.
- `POST /api/library/voice-transcription-live/:id/cancel` with an empty JSON object ends the stream. A completed or already cancelled ID is safe to cancel again.

Every audio request requires the original signed-in session, explicit current owner header, allowed origin and both current grants. The first provider connection sends configuration and waits for a successful initialization response before sending PCM. The server permits one reservation per account and limits concurrent, idle and total stream time. Cancellation, transport loss or service shutdown releases the provider connection. The relay retains only the current recognition result in memory and has no audio or result history. Recording audio that already reached Doubao before cancellation remains subject to the provider's processing terms. Once live audio may have been submitted, retain the original if the result is unknown and avoid replaying it through the legacy path.

## After-stop transcription for earlier clients

The after-stop adapter connects to `bigmodel_nostream` and returns only the final full result after explicit submission. Nonpersistent deployments do not start live sessions.

1. Upload and complete the original through the existing `/api/library/chat-voice/:id` routes. Keep the returned receipt and local original.
2. Read authenticated `GET /api/library/voice-transcription-capabilities`: `{available:boolean}`. This checks credential configuration, not provider entitlement or live health.
3. Convert the explicit recording to mono 16 kHz signed 16-bit PCM WAV. Send `POST /api/library/chat-voice/:id/transcription` with `{sourceSha256,audio}` where `audio` is canonical base64 WAV and `sourceSha256` comes from the completed original receipt. Include the current `X-Reader-Owner` and session. The WAV limit is 3 MiB (about 98 seconds); the server rejects oversized bodies before decoding. The provider receives PCM from that validated WAV.
4. An unconfigured instance returns `{available:false}`. Success returns `{available:true,text,provider:"doubao",model:"volc.seedasr.sauc.duration"}`. Preserve the exact returned wording as an editable transcript; never silently substitute old recognition text after an error.

The original ID, original hash, current account and completed upload must match. A durable `submitted` receipt is stored before opening the provider connection. Concurrent requests cannot create another attempt. A completed result is returned again for the same source and PCM hash, including after a server restart. Different PCM under the same ID returns `409`.

Timeout, transport failure, invalid provider output or a crash after submission leaves the attempt submitted/unknown. These states return `409` on another request and never resubmit automatically. Keep the recording and draft recoverable. An operator must reconcile the provider request ID and billing before authorizing a separate attempt; this API has no retry/reset operation. Account changes withhold the result from the changed session while preserving the completed result in the original account.

## Verification limits

Unit/integration tests use synthetic recordings, temporary private stores and a local WebSocket server. They cover framing/authentication, final-only results, malformed/oversized responses, ownership, WAV bounds, cache/restart behavior and uncertain-request isolation. Passing them does not establish real provider recognition quality, entitlement, hosted deployment or physical-device microphone quality. Record those checks separately.

Official references checked on 2026-11-08: [ASR 2.0 request parameters](https://docs.volcengine.com/docs/doubao-voice/unidirectional-streaming-automatic-speech-recognition-websocket?lang=zh), [binary protocol](https://docs.volcengine.com/docs/doubao-voice/large-model-streaming-automatic-speech-recognition-api-1?lang=en), [integration flow](https://docs.volcengine.com/docs/doubao-voice/access-must-read-1-1?lang=zh), [legacy authentication](https://docs.volcengine.com/docs/doubao-voice/old-version-console-authentication-reference-example?lang=zh).
