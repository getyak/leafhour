# GET-431 — a reading session on the island

Spec: https://linear.app/getyak/issue/GET-431

Replace the waveform/green media hierarchy with a custom leaf/page mark. Compact/minimal presentations have zero visible text; compact trailing is a thin, known-position ring; playback actions stay in the expanded/lock-screen presentations. Expanded and lock-screen presentations prioritize one chapter/title line, with playback and an accessible stop action, no paused label or elapsed timer. A hairline shows only a known current spoken-text position, never an estimated book duration/progress.

Reuse current token-scoped App Intents and activity lifecycle; mark/body opens the existing reader through an explicit app link, never selects another account/book. Shared presentation views support native synthetic snapshot checks without claiming a real Dynamic Island rendered or accepted. Validate playback ownership, stale token/lifecycle behavior, optional position normalization/serialization, native source compilation and compact/expanded/lock-screen typography at narrow/accessibility sizes. Independently review before PR and exact-head CI merge; physical island acceptance stays separate.
