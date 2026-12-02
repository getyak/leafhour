# Verify the Web note before clearing its draft

A save receipt must match the submitted note, passage, book and edition when supplied, and the exact quotation and its layer. The same check applies to the notes list on reopen and to notes saved alongside annotations. A mismatching receipt keeps the submission available for confirmation.

Compiled Chromium opened a synthetic Alice note composer on an isolated local account. The service stored the correct note while the browser received a success response with a different edition and quotation. Before the fix, the draft cleared and the UI reported success. With the fix, the composer kept the text and showed that the save remained unconfirmed. Reopening read the correct stored record, cleared the pending submission, and kept the newer unsent draft. Exactly one save request reached the service.

The local production build and 131 focused note, draft and annotation tests passed.
