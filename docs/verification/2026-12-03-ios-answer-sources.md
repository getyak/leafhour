# iOS answer sources

Ordinary completed reading answers display their saved quotes under Answer Sources. Original, literal translation, and interpretive translation are labeled separately. Draft translations are marked. A source can open in the current reader when the book, edition, chapter, passage and original text all match. The reader opens at the paragraph boundary so it preserves the selected reading layer without guessing a character offset. Other references remain readable.

- iPhone 17 Pro simulator, iOS 26.4. Nine targeted app tests passed, including valid, stale, foreign, and translation references and three existing reader-opening checks.
- The isolated DEBUG UI test ran with `LEAFHOUR_BUNDLE_ID=org.leafhour.experience.testing`. It opened a saved answer in the reading panel, expanded Answer Sources, verified the exact quote, and tapped View in Book. The captured reader showed chapter 2 paragraph 3 at the top of the page. The generic bundle cannot load this fixture, and the initial attempt with the generic bundle timed out on the empty shelf.
- The server payload shape was checked with the local isolated fixture. The checks used synthetic books and responses. TestFlight and physical-device verification are pending.
