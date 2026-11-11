# Quiet reading evidence

The user approved the source-evidence direction from the CrommaCode study and
requested implementation: show what the Agent consulted, report the result,
and let a source return to its actual passage while keeping reading quiet.

Keep one initially collapsed disclosure below an answer. Opening it reveals
ordered tool receipts and source quotations directly, without a second source
disclosure. Receipts name the authorized book/chapter or search query, and show
returned counts, empty results, partial delivery or failure. Failure remains
visible outside the collapsed disclosure. No animation, new audio, background
generation or automatic disclosure is added.

The server derives bounded receipt metadata from actual tool arguments and
successful authorized results, never from model prose. Each call has an ID so
concurrent calls and retries remain separate. Receipts are operations, not a
count of unique sources or proof of reading/comprehension. Denied reads expose
no inaccessible book title; provider errors and raw tool payloads stay private.
Older receipts remain readable with their existing generic tool names.

The existing 48-row activity window stays a storage/display window, not a tool
budget. A separate incomplete-evidence flag survives truncation and portable
restoration, including older failed receipts. A truncated list says it contains
recent operations instead of presenting its length as the full history.

Quotation links carry the stored book, passage, source version and text layer.
In-page navigation is used only when the current reader has the matching
version and visible text layer; otherwise the existing version-checked reader
route handles navigation. Modifier clicks and unsent drafts retain existing
behavior. A changed source must not silently open an unrelated version.

Alternatives considered: changing labels alone cannot recover missing targets;
a persistent live activity panel competes with prose. The chosen implementation
extends actual receipts and the existing collapsed evidence surface.

Scope: Web reading/chat and cloud tool receipt metadata. Keep existing account,
book, private-note, translation and generation permissions. No native iOS
release, model call, preview deployment or publisher bypass is part of this work.
