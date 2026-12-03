# Mac resume inside a long passage

On macOS 15 or later, the reader uses the rendered line of a saved source character to restore a position inside visible original text. The line is located in the current SwiftUI layout, so the same source checkpoint can land on the appropriate line at a different width. Older macOS versions and passages whose rendered text cannot be verified keep paragraph-level placement.

Verified on macOS 26.3.1 on 2026-12-03. All 15 Mac package tests passed. The native reading window test imports a synthetic text with repeated emoji before the saved character, mounts the production reader, and verifies that the scroll viewport moves inside the passage while the exact source checkpoint stays selected. The regression failed at the paragraph start before the layout-based restore was ordered after paragraph mounting.
