# Download an unavailable iOS answer source on demand

When the cited original edition is on the account shelf, the conversation offers Download and View Source. The reader opens after the offline copy is saved and the edition, chapter, passage and exact excerpt match. Progress and Cancel appear in the conversation. Returning from the source restores the expanded answer, where a saved copy now has the direct View in Book action.

- The iPhone 17 Pro simulator regression initially failed on the missing download action. It then downloaded the fixture edition, opened chapter 2 paragraph 3, and returned to the same answer.
- The existing downloaded-source round trip passed. Eight reader-opening and guide tests also passed.
- A separate simulator flow cancelled a slow download and verified that the quote and download action remained available in the conversation. Physical-device and production verification remain pending.
