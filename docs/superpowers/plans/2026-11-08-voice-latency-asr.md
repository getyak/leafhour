# Voice latency and Chinese recognition repair

Goal: repair repeated natural-reading waits and recognize held Chinese/English questions without losing original audio or send intent.

The user authorized implementation and account-backed testing. Reuse the current checkout, preserve unrelated output, and deliver through a reviewed PR. No provider subscription, credential creation, direct production push or TestFlight upload is implied.

## Playback

- Measure the current source-bound path against the designated test account.
- Add regressions for preparation ahead of playback and continuous downloaded clip scheduling. Keep generation bounded, cancel on navigation/pause, retain owner/version/text checks and durable unknown-request reconciliation.
- Prefer the existing provider/voice; do not silently replace the user's voice for a latency claim. Short first clips reduce complete-clip waiting; bounded lookahead removes repeated cold starts at passage boundaries. Incomplete audio must not become verified ready audio.
- Run affected server/Core/App tests and actual generated audio through native output. Record provider latency separately from audible playback boundaries.

## Recognition

- Server owns Doubao streaming ASR 2.0 credentials and protocol. Native sends only this explicit recording, converted to mono 16 kHz PCM WAV; retain original CAF separately.
- Contract: POST `/api/library/chat-voice/:id/transcription`, body `{sourceSha256, audio: <base64 WAV>}` after the original voice upload. GET `/api/library/voice-transcription-capabilities` returns availability. POST returns `{available:false}` when unconfigured, otherwise `{available:true,text,provider,model}`. The original receipt/owner must match; completed transcription is idempotent and uncertain submitted requests must not silently bill again.
- Automatic Chinese/English recognition: omit forced language; preserve actual wording, disable semantic rewriting, never include notes/history. Provider failure keeps original and draft recoverable and must not send incorrect fallback words silently.
- Add server protocol/auth/idempotency regressions and native handoff/source/owner/failure regressions before implementation.

## Delivery

- Verify real test-account server and native identity; inspect actual reading, playback and held AI capture UI. Simulator microphone checks do not establish physical-device speech quality.
- Review combined changes, run affected checks/build and existing CI gates, create PR and follow through actual normal merge. Follow existing publishing policy and report hosted/native release states independently.

## Contextual illustrations and operator configuration

- The user additionally authorized storing the supplied provider credentials on the local machine, cloud production environment and remote Mac, and updating the Notion registry. Keep credential values in private configuration; publish variable names and references only.
- Expose one scene-image tool only for explicit current-user generation/revision requests. Source text, quoted instructions, negative requests and explanatory questions cannot grant this capability. The agent constructs a complete prompt from the permitted conversation and reading context.
- Keep one durable dispatch per turn, verified owner-scoped PNG originals and receipts. Persist images independently from later text-answer completion; display and export/restore actual assets on web and iOS, including after text failure.
- The user separately requested ASR 2.0 activation. The existing application received the free 20-hour/3-concurrency trial; no paid package was purchased.
