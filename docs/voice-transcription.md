# Voice transcription

Leafhour keeps the original recording and transcribes only an explicitly submitted voice message. The server holds Doubao credentials. Audio is not combined with book text, private notes, chat history, images, or hotwords.

Set `DOUBAO_ASR_API_KEY` for the new Volcengine console, or both `DOUBAO_ASR_APP_ID` and `DOUBAO_ASR_ACCESS_TOKEN` for the legacy console. When both modes are configured the API key takes priority. A Secret Key is not used. Empty or incomplete credentials leave the capability unavailable. The application must have streaming ASR 2.0 enabled in the Volcengine console for `volc.seedasr.sauc.duration`; a valid credential alone does not grant that resource. Service activation and provider charges remain an operator decision. A resource permission failure must not silently select ASR 1.0 or a different model.

The adapter uses Doubao streaming ASR 2.0 resource `volc.seedasr.sauc.duration` at `wss://openspeech.bytedance.com/api/v3/sauc/bigmodel_nostream`. It omits `audio.language` for automatic Chinese/English recognition, disables semantic rewriting (`enable_ddc:false`) and number normalization (`enable_itn:false`), and returns only the final full result. Binary messages use the documented version 1 framing, big-endian lengths, gzip payloads and final-package flag. Error text, recognized words and credentials are not logged.

## Client contract

1. Upload and complete the original through the existing `/api/library/chat-voice/:id` routes. Keep the returned receipt and local original.
2. Read authenticated `GET /api/library/voice-transcription-capabilities`: `{available:boolean}`. This checks credential configuration, not provider entitlement or live health.
3. Convert the explicit recording to mono 16 kHz signed 16-bit PCM WAV. Send `POST /api/library/chat-voice/:id/transcription` with `{sourceSha256,audio}` where `audio` is canonical base64 WAV and `sourceSha256` comes from the completed original receipt. Include the current `X-Reader-Owner` and session. The WAV limit is 3 MiB (about 98 seconds); the server rejects oversized bodies before decoding. The provider receives PCM from that validated WAV.
4. An unconfigured instance returns `{available:false}`. Success returns `{available:true,text,provider:"doubao",model:"volc.seedasr.sauc.duration"}`. Preserve the exact returned wording as an editable transcript; never silently substitute old recognition text after an error.

The original ID, original hash, current account and completed upload must match. A durable `submitted` receipt is stored before opening the provider connection. Concurrent requests cannot create another attempt. A completed result is returned again for the same source and PCM hash, including after a server restart. Different PCM under the same ID returns `409`.

Timeout, transport failure, invalid provider output or a crash after submission leaves the attempt submitted/unknown. These states return `409` on another request and never resubmit automatically. Keep the recording and draft recoverable. An operator must reconcile the provider request ID and billing before authorizing a separate attempt; this API has no retry/reset operation. Account changes withhold the result from the changed session while preserving the completed result in the original account.

## Verification limits

Unit/integration tests use synthetic recordings, temporary private stores and a local WebSocket server. They cover framing/authentication, final-only results, malformed/oversized responses, ownership, WAV bounds, cache/restart behavior and uncertain-request isolation. Passing them does not establish real provider recognition quality, entitlement, hosted deployment or physical-device microphone quality. Record those checks separately.

Official references checked on 2026-11-08: [ASR 2.0 request parameters](https://docs.volcengine.com/docs/doubao-voice/unidirectional-streaming-automatic-speech-recognition-websocket?lang=zh), [binary protocol](https://docs.volcengine.com/docs/doubao-voice/large-model-streaming-automatic-speech-recognition-api-1?lang=en), [integration flow](https://docs.volcengine.com/docs/doubao-voice/access-must-read-1-1?lang=zh), [legacy authentication](https://docs.volcengine.com/docs/doubao-voice/old-version-console-authentication-reference-example?lang=zh).
