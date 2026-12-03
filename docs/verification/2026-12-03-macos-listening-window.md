# Mac listening window

The playback bar and the Window menu open an independent floating player. Option-Command-Shift-L toggles the window. Its compact and expanded presentations control the same listening session. Hiding the panel or closing the reading window while listening preserves playback. Its screen position is restored inside the available display area, and the playback checkpoint loop belongs to the player.

With parallel reading, the player opens expanded and follows the reader's language order and chosen translation. It also expands on a switch to parallel reading until the user explicitly chooses the compact presentation. It marks the narrated text and shows the matching passage on the other side. Sentence boundaries are used where they are known. Older audio can expose only the verified clip. A missing translation has its own empty state. Returning to the book captures the current source anchor and, when available, the translation's separate UTF-16 offset.

## Local evidence

- Built and verified the ad hoc signed Mac app on macOS 26.3.1. Opened the isolated device library and started the bundled Alice edition. The compact window showed the localized controls and the book title in a 374 × 64 point frame. A signed candidate kept reading and updating its floating text after the main reading window closed.
- The final desktop suite passed all 66 tests, including ten listening-window tests. Coverage includes language order, missing translation, passage changes, original replay, separate translated offsets, return from the shelf, comparison expansion, visibility and session continuity, and placement with simulated display removal. Two existing online-audio fixtures also check the floating text with and without timing data. An earlier full run timed out in the existing native paragraph-layout test. The same test passed in the final full run.
- Rendered and inspected the compact and bilingual panels using the production SwiftUI view and an isolated bilingual fixture.
- The final full app smoke run did not confirm reopening the closed main window or physical mouse focus in another app. Exact book and text-layer return positions passed the isolated automated tests. Production cloud audio, physical display removal, Stage Manager, and VoiceOver speech were outside this local check.
