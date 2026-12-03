# Mac selection and reading along

The Mac reader exposes Listen from Selection, Ask about Selection and Copy after a native text selection. Play uses the source offset at the selection's start, including an offset within a sentence. Ask attaches the selected source excerpt and keeps ordinary conversation submission explicit. A selection inside a translation can be copied or used to listen to or ask about the corresponding original paragraph, without asserting sentence alignment.

The reader follows the actual spoken source sentence and shows a labeled location button in the local player. The current source paragraph can display its matching cached translation below it. A missing translation is labeled and does not start a request. The reader reuses the source-position layout for saved quotations and book links.

## Evidence

- Compared the original local build with the revised application. The existing launch path held an older build with the original two-row player. Replaced its app bundle with the verified build and kept a copy of the prior bundle.
- Opened the original launch path with an isolated library and the bundled Alice edition on macOS 26.3.1. Dragged inside a sentence to reveal the selection strip, attached just the chosen span in the Agent panel, and started playback from a second selection. Scrolled away and used the player location button to return to the current highlight. The final launch also confirmed that starting playback clears the text selection. The bundled book has no translation in this manual fixture.
- The desktop tests include an actual reader window with a verified translation below its listening source, precise source selection after an emoji and repeated Markdown text, and existing source-line navigation. All 39 desktop tests passed.
