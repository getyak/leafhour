# macOS paragraph selection

Verified on December 4, 2026 with the locally signed debug app and an isolated library containing the bundled Alice edition.

- Clicking prose selected one paragraph and exposed Copy, Ask, Listen and Add Note below the text. The outline and controls did not cover the last line.
- The Copy button put the full displayed paragraph on the clipboard.
- Opening the reading conversation after a paragraph click attached that paragraph. Clicking the next paragraph while the conversation was open replaced the reference and kept the draft. Removing the attachment cleared the reference and kept the draft.
- Dragging over prose still showed the native text-selection actions. It did not attach a paragraph to the conversation.
- The macOS SwiftPM suite ran 86 tests with 84 passing and two opt-in playback tests skipped. The added regression test used an isolated service fixture to verify that submission used the second paragraph and that the sent reference survived reopening the conversation.
- Whole-paragraph questions use the existing original-source passage anchor. Copy uses the visible text layer. No production AI request or public macOS release was performed for this verification.
