# macOS playback follow and background sound

Verified with a signed local build on Apple silicon and macOS 26.3.1, using an isolated library and the bundled public-domain edition of *Walden*.

- With the Forest backdrop on and the Mac system voice reading “Economy”, the small margin marker moved between lines. The page advanced automatically when the spoken line approached the bottom of the viewport, including within a single long paragraph.
- Starting narration while Forest sound was playing stopped the background audio and disabled its play control. Pausing narration made the play control available again with background sound off. Repeated the quick close, pause or resume, and reopen sequence eight times to verify that the native popover stays stable during audio changes.
- The macOS Swift suite exercised in-paragraph scrolling and resuming follow, cancellation of background preparation, and a fixture with per-word Seed timing. The fixture verified that a timing offset applies only to its matching text and layer. Two opt-in model checks were skipped.

The native check used the Mac system voice. The Seed timing check used isolated audio fixtures.
