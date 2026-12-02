# Cross-device reading and Agent verification

## Web

- Opened the published Tao Te Ching reader and reproduced the translation label breaking across several lines in a 1280 px viewport. The adjacent AI control reached the edge of the dock.
- In the isolated browser build, all five controls stayed inside the dock and had click targets at least 44 px wide and tall at 320, 390, 768, 1280, and 1440 px. At 1280 and 1440 px the dock stayed to the right of the text. Translation opened the reading settings and AI opened the sign-in dialog for a guest. The translation fixture had no live provider.
- Turned from chapter one to chapter two and navigated to the library 62 ms after the chapter click, within the 450 ms autosave delay. The temporary account's server-side records reported chapter two at revision 1, and the shelf linked back to that passage. The guest regression test confirmed that guest positions stay in browser storage without queuing an account write.
- A synthetic 210 KB answer split across network chunks failed in the original Web decoder. The updated decoder displayed the preview and returned the full saved answer. The existing aggregate transport cap still applies. The first-load reader JavaScript stayed under its 320 KiB budget.
- The shared keyboard focus styling now applies to the homepage language menu, guide links, and reader return controls. Opening the language menu by keyboard focused its close button, which displayed the outline. Escape returned focus to the language menu trigger.
- Node 22 passed the 275-test focused run, including the component foundation suite, and the Web build. The full run before the keyboard follow-up executed 6,076 tests, with 32 failures and 16 skipped. A targeted rerun on the original checkout reproduced 32 failures across the affected groups, including audio and reader fixtures, copy review, keyboard focus, and parts of library and guide testing.

## Native

- The shared core suite executed 536 tests with two skipped and zero failures. The new sync tests reproduce a rejected position write, reconciliation against the latest cloud revision, and a second rejection that leaves the local checkpoint pending with an error. The native conversation test verified that a saved reply survives a trailing error frame on iOS and macOS.
- The iOS simulator build and all three native reader-opening tests succeeded. The dedicated simulator verified the server account and the on-device identity with the previously installed development build. The current build and the peer-device write race were verified separately.
- The macOS suite passed nine tests after the desktop app entered main in PR #480. The synthetic shelf exercise covered newer activity from another device, newer real reading on the Mac, and preserving the latest genuine reading activity after an unrelated book is opened. The original checkout was preserved. The local app package built and passed strict signature verification.

The signed-in browser checks used a temporary local account and the bundled public-domain text. Real device-to-device production sync, Apple distribution, and a production model response were not exercised for this change.
