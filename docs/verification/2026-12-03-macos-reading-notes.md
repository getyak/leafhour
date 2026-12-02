# Reading notes on Mac

The Mac reader can start a note from a text passage or from Reading Notes in the toolbar. The editor shows the original excerpt beside a separate space for the reader’s own words. Drafts stay on the device. Saving an account-book note uses the existing sync queue and keeps its verified edition and paragraph ID.

- A signed local test app with a synthetic book was used to write a draft, close the book, reopen it, restore the exact draft, save with Command–Return, and return to the original paragraph. The final panel exposed the paragraph action to accessibility tools.
- Eleven Mac package tests passed. The new test verified an on-disk draft, its conversion to a single saved note, and the account-scoped HTTP submission with matching edition, paragraph, original quote and note body.
- The recorded HTTP exchange used an isolated fixture. Production and other-device receipt remain unverified.
