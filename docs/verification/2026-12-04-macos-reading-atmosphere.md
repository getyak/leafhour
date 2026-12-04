# macOS reading appearance and atmosphere, December 4, 2026

The locally signed app ran on Apple silicon with macOS 26.3.1. The GUI check used a temporary library and the bundled public-domain *Alice’s Adventures in Wonderland*.

- Opened the native appearance popover and switched from Sage to Dusk. The page, text, toolbar, and popover changed while the chapter stayed open. Reopening the book kept Dusk.
- Opened the atmosphere popover in English and Simplified Chinese. Selected Forest, enabled the backdrop, started playback, switched to Seaside while playback was active, and paused. The active state returned to Play after going back to the shelf and reopening the book. The scene and backdrop were restored after restarting the app.
- Inspected native screenshots at 1210 and 760 points wide. The photo faded into the paper before the text column at the wider size and receded at the narrower size. The panels fit at both widths.
- The macOS Swift suite passed 64 tests. Two existing opt-in tests were skipped. Both new tests passed, covering preference restoration and the PCM loops for the five bundled nature recordings and four original scores. Three existing Web atmosphere tests passed. The SwiftPM app bundle contained the photos, native-playable sound files, and source notices. XcodeGen put the same resource folder in its generated app target.

The GUI check verified the playback state reported by the native engine. Subjective audio quality and the measured output level during narration were outside this check.
