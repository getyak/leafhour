# Mac reader toolbar, contents, and notes

The signed local app ran on macOS 26.3.1 with the bundled public-domain edition of *Walden* and an isolated library.

- Scrolled down in Economy and saw the toolbar controls dim. Hovering over Reading Appearance restored its icon. Scrolling back up restored the rest of the controls. The chapter remained readable and the controls stayed in place.
- Opened Contents with the Forest backdrop, switched to Seaside, and opened a long-titled chapter from the outline. The current chapter highlight followed navigation. Inspected the outline and the notes sidebar at 1100 and 760 points wide.
- Opened Reading Notes in the right sidebar, entered a draft, switched to AI, and recovered the draft on switching back. Saved the note and used its paragraph link with the sidebar still open. The saved note was available after relaunch.
- The Swift package suite reported 68 tests, with 2 opt-in audio checks skipped and 0 failures. The new toolbar test covers small changes in scroll direction and programmatic restores.

One accessibility-driven opening of the atmosphere popover while the app was in the background crashed during an AppKit resize. Opening the popover by clicking in the active window passed. Account sync and PDF toolbar dimming were outside the live GUI check.
