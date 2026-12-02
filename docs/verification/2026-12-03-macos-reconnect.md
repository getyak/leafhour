# macOS reading changes after reconnect

On account startup and whenever My Library refreshes, macOS checks locally saved account books for pending reading positions, new notes, and reading-time snapshots. It reuses the existing sync worker, including the account and edition checks, position revision, and current-reader ownership rules. A clean cached book adds no records request. The shelf refreshes its activity dates again after syncing pending records.

- A macOS fixture seeds a local checkpoint without enqueuing it in memory, starts the app with records unavailable, reconnects, then refreshes with the book closed. It checks the saved position receipt and the next server read, including passage and character offset. It also verifies that the next clean refresh makes no records request. This test failed before the recovery change.
- All 11 macOS package tests passed. LeafhourCore reported 536 tests, 2 skipped and 0 failures.
- These checks used an isolated local account fixture. Production and a physical second device were outside this verification.
