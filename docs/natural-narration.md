# Native natural narration

Implemented 2026-11-08. Merge, hosted deployment, installed app version and physical-device acceptance are separate states; see the verification record for executed checks.

For an authenticated book already synchronized to the account, the iOS player loads the server's configured natural voices. Automatic selection prefers Qwen for Chinese and ElevenLabs for English/other text, then another configured provider if the preferred provider is absent. This selects before submission; a failed or potentially billed request is not silently retried with another provider. Manual Qwen, MiniMax and ElevenLabs choices are available. System voices remain selectable for offline use. Opening a device-local book does not upload it or start speech generation.

The default verified models are `qwen3-tts-flash`, `speech-2.8-hd` and `eleven_v4_turbo`. The ElevenLabs integration uses its official Text to Dialogue WebSocket. Provider keys and provider voice identifiers stay on the server; `.env.example` lists configuration names and public example voice IDs.

An explicit play action prepares at most 1,000 UTF-16 units from the current original/translation layer. Native verifies the exact server-derived text before creating a session. The existing service segments it into clips of at most 200 UTF-16 units, validates the current account/book/source version, enforces its generation reservations and stores owner-scoped audio. Native verifies the returned source selection and raw SHA-256 before playback. It never submits an arbitrary narration script.

Pause cancels unfinished generation and retains already downloaded audio and its actual play position. Explicit resume waits for cancellation acknowledgement, starts a new request identity and reuses ready server clips; downloaded ranges are not queued twice. Seeking, changing voices and leaving the reader retire obsolete work. A source mismatch or provider error retains the current source position and offers system speech.

Cloud providers currently supply audio clip boundaries through this interface, not verified per-word alignment. The player reports real played clip boundaries; it does not fabricate word timestamps. System speech retains its existing word callbacks. CommonMark is derived independently on the server and checked against native visible text. GFM tables, cross-paragraph references or retained-source layouts that differ are rejected before generation; system speech remains available.

Existing hosted limits remain: 20 provider generations per account/hour and 100/day. Cached clips do not require a new generation. First-time continuous cloud listening can reach these limits; this change does not authorize higher platform capacity, subscriptions or automatic paid failover. Web narration and guide roles keep their existing Gemini behavior.

Held voice capture still sends the original recording with genuine recognized words. Recognition follows user/app language preferences, prefers on-device Apple recognition when supported, and receives only bounded explicitly supplied book/chapter vocabulary. Its level meter uses actual microphone RMS, throttled to 15 updates/second. Each recording owns finalization and cancellation; late final words can arrive within the existing 3-second fallback. No model rewrites the user's transcript.

Official contracts: [ElevenLabs realtime dialogue](https://elevenlabs.io/docs/api-reference/text-to-dialogue/ttd-websocket), [Qwen TTS](https://help.aliyun.com/zh/model-studio/qwen-tts-api), [MiniMax synchronous speech](https://platform.minimax.io/docs/api-reference/speech-t2a-http), [Apple live speech recognition](https://developer.apple.com/documentation/speech/recognizing-speech-in-live-audio).
