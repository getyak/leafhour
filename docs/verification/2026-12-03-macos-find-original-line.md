# Mac Find opens the original line from Translation mode

Finding an original word or phrase temporarily shows the matching passage's original text. The same passage can return to its translation. The saved reading setting stays in Translation mode. Original PDF navigation keeps the PDF open.

The AppKit-hosted reader test used the shared search result for a bold original line deep in a long Markdown passage with a Unicode prefix. It scrolled directly to the original line from Translation mode and returned to the translation. Source mapping verifies that the Markdown projection matches what the reader renders. The standalone Mac package passed 16 tests.
