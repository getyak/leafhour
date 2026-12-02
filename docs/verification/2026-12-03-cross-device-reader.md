# Cross-device reading and Agent verification

## Web

- Opened the published Tao Te Ching reader and reproduced the translation label breaking across several lines in a 1280 px viewport. The adjacent AI control reached the edge of the dock.
- In the isolated browser build, all five controls stayed inside the dock and had click targets at least 44 px wide and tall at 320, 390, 768, 1280, and 1440 px. At 1280 and 1440 px the dock stayed to the right of the text. Translation opened the reading settings and AI opened the sign-in dialog for a guest. The translation fixture had no live provider.
- Turned from chapter one to chapter two and navigated to the library 62 ms after the chapter click, within the 450 ms autosave delay. The temporary account's server-side records reported chapter two at revision 1, and the shelf linked back to that passage.
- A synthetic 210 KB answer split across network chunks failed in the original Web decoder. The updated decoder displayed the preview and returned the full saved answer. The existing aggregate transport cap still applies. The first-load reader JavaScript is 325,952 bytes, under its 320 KiB budget.
- Node 22 passed the 258-test focused run and the Web build. An earlier full run failed 34 of 6,075 tests, with 16 skipped. A targeted rerun on the original checkout reproduced 32 failures across the affected groups. The known groups include audio and reader fixtures, copy review, keyboard focus, and parts of library and guide testing.

## Native

- The shared core suite executed 535 tests with two skipped and zero failures. The new sync tests reproduce a rejected position write, reconciliation against the latest cloud revision, and a second rejection that leaves the local checkpoint pending with an error.
- The iOS simulator build succeeded. The dedicated simulator verified the server account and the on-device identity with the previously installed development build. The current build and the peer-device write race were verified separately.
- The macOS app remains a separate untracked implementation in the original checkout. Its desktop suite passed six tests with the original workspace changes preserved. A synthetic library exercise confirmed that a recent activity on another device outranks a local book that was merely opened, and that a newer real reading action on the Mac takes precedence. A separate snapshot also passed the same desktop suite with the shared sync change applied.

The signed-in browser checks used a temporary local account and the bundled public-domain text. Real device-to-device production sync, Apple distribution, and a production model response were not exercised for this change.
