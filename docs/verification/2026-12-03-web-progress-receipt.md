# Recover a lost Web position receipt

The reader recognizes an already saved position after a lost response only when the current edition, source anchor, reading time, view preferences and next server revision all match the pending checkpoint. A different position continues through the existing choice flow.

- The isolated browser fixture saved a reading position and returned HTTP 503 instead of the receipt. After reopening, the same paragraph was visible, the position choice stayed hidden, and the server still recorded one write at revision 1.
- All 173 targeted Web tests and the hosted build passed. Coverage includes a late exact receipt while the reader is already interacting, plus different positions, timestamps and preferences.
- The browser used synthetic account data and a bundled public-domain book.

A follow-up test verifies that an exact source checkpoint stays pending when the recovered receipt omits the original character offset or returns a different one.
