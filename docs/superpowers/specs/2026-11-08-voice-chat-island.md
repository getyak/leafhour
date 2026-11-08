# Reader voice messages, conversation scrolling and listening island

The user clarified that reader voice is asynchronous Chat input. Releasing a successful recording submits the user's actual words and original audio. Chat shows that message and the eventual answer. It must not add a second confirmation, a supplementary-text editor, or a post-send cancellation workflow.

## Interaction

- Keep the existing tap-to-open / hold-to-record control. While recording, show actual recognition and release/slide feedback. Keep its hit target alive from touch-down, including the recognizer's initial delay. Give unavailable capture explicit feedback instead of silently ignoring a hold.
- Serialize outgoing questions in a durable, account/book/version-bound outbox. An earlier AI answer must not prevent another recording. Original retention remains before submission. Preserve unrelated composer drafts and immutable source references.
- Outgoing voice appears as an ordinary user message with its actual words and audio. Queued/recoverable states use a small inline status/retry. Interrupted recordings without send intent never submit automatically. Recognition failure never fabricates a transcript or pretends the AI understood audio.
- The implicit reading position remains source context. Only an explicitly selected excerpt becomes a visible user quotation. Opening Chat while final words are being recognized is allowed and starts at the latest messages without inserting the reading guide.
- Keep a single history scroll surface and a one-point end marker. Browsing history must not resize its composer. Touch tracking pauses automatic following before a drag competes with a streamed answer. Returning to latest explicitly resumes it. Retain selectable text.
- The compact listening island uses bounded symbols. Expanded identity and actions belong below the camera, with no text in the camera-side regions. Actual system playback and widget actions remain unchanged.

## Audio handoff

Allowing Chat to open during final recognition must not let that old recognition task deactivate a newer microphone or voice-message player. Chat capture and message playback claim an audio-session lease before authorization or file-download awaits. Shared-session activation and retirement both verify current ownership and the reader's generation. A pending task that loses ownership cancels before changing the audio category or starting I/O.

An explicit Chat audio claim suspends the previous reader before changing the session. Its monotonic intent revision survives lease release, so an older capture cannot auto-resume the book after a newer audio action has ended. The reader's automatic resume is bound to that capture's own intent; cancellation before native capture starts uses the pre-capture snapshot. These process-local revisions do not enter voice receipts, transcripts or cloud records.

## Evidence and limits

Baseline main is `3eb38d88`. Apple-validated TestFlight receipt: 0.1.0 / 1.1.5, source `3eb38d88`, run 42444609621. This proves uploaded/processed code, not installation on the user's phone. PUA discovery found no connected iPhone in this session. Native synthetic tests do not prove microphone recognition or a physical camera-cutout layout.

## Alternatives

Keeping recovery editors conflicts with the requested chat model. Allowing simultaneous mutation of the existing request state risks lost messages. A serialized durable outbox reuses the established request and idempotency flow while keeping capture independent of AI execution. Expanded content below the camera avoids estimating the hardware cutout from device names.
