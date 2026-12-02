# Return from a Web workspace note to its passage

The note detail shows the source action above the quotation disclosure. On a narrow screen, selecting a note focuses its heading and brings the detail into view. If the book has been replaced with a different edition, the action opens the book and preserves the note and any open draft.

In the compiled Web build, Chromium at widths of 390 and 1280 pixels displayed the link with the quotation closed. It opened the exact synthetic iPhone note on an Alice passage. Browser Back restored the same selection in the workspace. Narrow-screen selection moved focus to the heading. Desktop selection kept its existing focus behavior.

The 122 focused workspace, notebook and locale tests passed. They include a changed-edition refresh that updates the source action while keeping the focused draft and its text. The production Web build completed locally.
