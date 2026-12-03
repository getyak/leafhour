# Live sentence listening

The reader can start at a source sentence and highlight the audio's current position. The Mac margin keeps sentence actions beside the prose. The in-reader player shows the current sentence, and the shelf preserves the playing book. Reopening the same Mac edition reuses the active playback session and its state writer.

“Ask This Sentence” opens the existing conversation with a verified quote where its existing quote protocol supports the source layer. “Listen to Answer” opts in to local speech while the answer is streaming. The text remains in the conversation, and book playback yields while the answer speaks.

## macOS desktop

- Opened the signed local build on macOS 26.3.1 with an isolated local library and the bundled public-domain Alice edition.
- Opened the margin menu beside a sentence and started from that sentence. The source highlight and player preview matched.
- Returned to the library, switched to another Mac application, and observed the playing state and successive sentences advance. “Return to Listening” reopened the original reader with playback still active.
- Asked about the current sentence. A deterministic local transport supplied delayed reply frames, with no provider request. Selected “Listen to Answer” during the reply. The book paused, the response arrived in stages and the active response sentence highlighted. After the final frame, the book continued from its retained point on explicit resume.
- The final signed build opened in Simplified Chinese and showed the localized player and sentence actions. All 37 desktop package tests passed.
- The new shelf regression reproduced the original stop and session loss before the implementation. The package tests also exercise streamed sentence boundaries, stop and stale frames, quote verification and restoration.

## iOS and Web

- The iOS simulator build compiled, linked and installed. The focused XCTest run stalled in CoreSimulator application launch, including after restarting the isolated simulator, before executing any cases. System voice uses the requested sentence; Standard Audio can start from the cached segment containing it.
- The compiled Web reader was exercised in Chromium with an isolated signed-in fixture and deterministic speech events. The sentence highlight used its exact source range. The same-document shelf preserved playback and returned to the current range. The Agent request carried an exact source quote. Its delayed response released completed sentences before the final frame. At 1440 and 390 pixels, the reader dock and player remained separately clickable.
- The post-integration Web rerun passed 40 tests covering reader startup, native text input, listening actions and streamed speech. A reader without local speech retains the existing listening options.
- On Web, voice availability and continued output under OS/browser suspension depend on the browser. The normal server chat quote protocol supports the original and verified default Chinese translation. For alternate translation targets, Web leaves exact-quote asking unavailable and iOS offers the corresponding original paragraph with an explicit label.
- This round did not exercise physical iOS output, a live model response, or product distribution through TestFlight.
