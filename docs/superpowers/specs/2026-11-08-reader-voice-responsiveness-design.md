# Responsive reading, listening and voice capture

Date: 2026-11-08. User-authorized implementation, independent sub-agent investigation, one reviewed PR. Source delivery, simulator evidence, Apple distribution and physical-device acceptance are separate.

## Intent and boundaries

Keep the existing quiet reading surface and source position. Remove the full-width white press flash, investigate cold listening and return-to-shelf latency at large-book scale, and make held voice capture understandable while speaking. No real uploaded book, account credentials, paid generation or external notifications are required for this verification.

## Decisions and alternatives

Navigation: retain the paper-tinted outer glass but make that container noninteractive; each existing button gets bounded neutral press feedback. Separate glass buttons would change grouping; opaque paper is a fallback if system glass still produces the defect. Keep rectangular hit areas of at least 44 points and existing accessibility identifiers.

Listening: replace repeated full-book chapter/resume lookup in view evaluation with a source-bound index/cache and prepare only the displayed chapter asynchronously. Hidden panels must not compute projection keys or prepare transcripts. Generation ownership prevents cancelled preparation from publishing late. Loading must not autoplay or move reading position. A loading cover or unconditional prewarming would conceal the cost and is rejected.

Exit: stop foreground work before local state/time flush and retain the existing persistence receipt gate. Do not dismiss before durable save or wait for network sync. Identify large-book CPU work separately from actual I/O; cached shelf remains available.

Voice: preserve the current hold/release-to-send contract, original recording and transcript ownership, with an expanded bottom capture bar outside the held button's layout. Present real live transcription, elapsed recording time, explicit cancel and explicit finish/send alternatives. Sliding upward arms cancellation immediately; sliding back resumes the send intent. A locked recording with a separate mandatory send step changes the existing contract and is not the default. Preparing release cancels; interruptions retain without auto-send; finalization cancellation invalidates late completion before ownership transfer. Empty transcription must not invent words or drop the original recovery path.

## Accessibility and motion

Respect Dynamic Type, VoiceOver, Reduce Motion, Reduce Transparency and Increased Contrast. Do not announce every partial word. Controls stay reachable in portrait, landscape and narrow bounds. No fake waveform, fake progress, scaling or long transition is introduced to imply work.

## Verification and quality target

Target: each of the four requested flows exceeds 95/100 on an evidence-backed review. This is a target, not an acceptance claim. Missing device evidence remains explicitly unverified. Scores cite tests, actual screenshots and timings and are not derived solely from implementer opinion.

Navigation rubric: feedback scope 30, routing/state 25, accessibility 25, display preferences 15, motion 5. Listening and exit: bounded work/responsiveness 35, position/playback correctness 25, persistence/cancellation 25, accessibility/recovery 15. Voice: visible feedback 25, cancellation correctness 25, live/final text 20, recording/recovery 20, accessibility/motion 10.

Exercise a synthetic book at 12,000-chapter scale, tail-of-book selection, saved/invalid listening resume, repeated mode switching, hidden-panel updates, permission races, cancellation while finalizing, partial/final transcript and no-transcript recovery. Capture native screens and retain complete test receipts. Synthetic recognition can verify UI and ownership, not physical microphone quality.
