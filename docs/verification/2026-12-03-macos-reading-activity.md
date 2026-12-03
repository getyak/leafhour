# macOS opening and reading activity

Opening a reader preserves the local checkpoint and leaves the asynchronous account resume eligible. The first scroll gesture or an explicit chapter jump registers reading activity. On macOS 15 and later, passage geometry updates can advance the checkpoint during a scroll and its momentum, while passive layout changes leave it alone. macOS 14 retains its existing geometry-based tracking.

- All ten macOS package tests passed, including continue-reading ranking, cached opening, and account restore.
- The developer build packaged successfully and its signature passed strict verification. Gesture and macOS 14 runtime verification remain pending.
