# Web changes type size without moving the current reading line

The reader uses the currently visible text point when applying an appearance change. The same layout restoration also handles an author-text checkpoint from another device.

The hosted build and 98 focused tests passed. In Chromium at 390 px, a synthetic source marker initially appeared 24 px from the top. It stayed there when the type size changed from 22 to 28 and then to 18. Before this change, increasing the type size placed the same marker 34 px lower. The existing playback test confirms that applying appearance still preserves the current narration and lookahead.
