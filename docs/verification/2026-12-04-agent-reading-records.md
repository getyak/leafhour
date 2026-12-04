# Account reading records in the hosted Agent

December 4, 2026

- The local HTTP test signed in with a synthetic account, enabled the reading-record grant, and ran the public shelf conversation route with a deterministic generator. It checked the returned reading history and source link, wrong-owner writes, mid-answer revocation, and the lack of access before and after the grant.
- Domain tests used isolated books and records to check overlapping time on iPhone and Mac, archived books, position-only history, finished and reopened marks, a saved goal, date ranges across daylight saving time, pagination, and a second account. Browser component tests covered saving and disabling the permission. The tool tests also exercised current-book and selected-text boundaries.
- The macOS Swift package executed 85 tests, including two skips for opt-in local speech fixtures, with no failures. The iOS app built for iOS Simulator. These checks used synthetic data and did not exercise a real model provider or a distributed native build.
- Local checks passed for 119 targeted Node 22 tests, the hosted Web build, the iOS simulator build, and the macOS package suite (83 passed, two speech fixture tests skipped). No paid model or physical device was used.
