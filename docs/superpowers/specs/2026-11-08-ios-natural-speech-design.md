# Native natural speech and held voice capture

Date: 2026-11-08. The user requested actual cloud narration, a real audio demonstration and refined held speech-to-text. Provider/interaction choices below are implementation decisions under that authorization.

## Experience

Offer natural narration for an authenticated, already synchronized book, alongside installed system voices for offline listening. Native playback uses the existing full player, source position, speed, pause/resume and system controls. Show the active service and preparation/error state. Do not silently send a device-local original to the cloud. A cloud failure offers the system-voice choice and retains position. Choose a natural default by actual provider availability and language; do not claim one universal best voice without a listening comparison.

Use the existing owner/book scoped audio prepare/session/clip/cancel lifecycle. No raw-text generation endpoint, client casting, credentials in the application, unrestricted blob downloads, full-book pre-generation or deployment bypass. Request one bounded source selection at a time, only after explicit playback. Reuse generated clips; pause/seek/voice changes cancel obsolete requests, including create-request races. Check account and source identity after every await. Native source/rendered-text mismatch must stop, never play the wrong words or invent character timing. Cloud clips without alignment report only real clip boundaries; system voices retain existing word callbacks.

Server advertises `naturalVoices` with `{id,label,provider,model}` using stable IDs `natural-auto`, `natural-qwen`, `natural-minimax`, `natural-elevenlabs`. Add these IDs to existing allowed voices when configured. Existing Gemini voice IDs and web defaults keep their behavior. A provider router accepts the existing `synthesize({turns,signal})` contract, routes natural IDs, and carries every selected model/voice in cache identity. `nativePlainText` is allowed only for exact original/translation source selections, derived by the server, with returned text checked by native playback; arbitrary submitted narration text is not accepted. No synthesized text is allowed to masquerade as original text.

Held input keeps release-to-send, up-slide cancellation, editable recovery, original audio retention and asynchronous ordinary chat semantics. Add real microphone-level feedback, locale selection based on app/user languages rather than book language, useful bounded contextual recognition vocabulary, and truthful preparation/finalization feedback. Do not rewrite recognized user words as an AI transcript. Cancellation must retire all pending callbacks; interruption must preserve recognized words and original audio according to the existing contract.

## Alternatives and validation

System-only speech remains the offline choice but cannot fulfill the requested cloud voice quality. Direct iOS provider calls would expose credentials and bypass account/source checks. The selected approach reuses server sessions with native playback.

Validate provider wire contracts against official documentation and mock regression tests, native account/source/cancellation tests, a real bounded Chinese/English speech sample, an iOS build and observed UI. Record actual audio generation, simulator playback, physical-device recording, merge and deployment separately. Use `test@cubxxw.com` for retained acceptance data after querying the actual authenticated identity. Samples contain newly written demo text or public-domain originals only.
