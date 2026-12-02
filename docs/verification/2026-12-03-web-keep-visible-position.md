# Keep reading at the visible position in Web

After resolving conflicting reading progress with **Keep reading here**, the reader stays at its current passage and submits that position against the newly read cloud revision. The earlier pending offline position remains in recovery. **Return to saved position** opens the cloud position.

Compiled Chromium at widths of 390 and 1280 pixels opened an Alice passage from an older pending checkpoint on an isolated local account with newer cloud progress. Scrolling advanced two and three passages, respectively. Before the fix, choosing to stay jumped back to the earlier passage, wrote it to the account, and reopened there on reload. With the fix, the visible passage stayed in place, became the next cloud revision, and reopened on reload. Both runs retained the older checkpoint in recovery. A separate 390-pixel run chose the saved cloud position and reopened it without a progress write.

The local production build and 78 focused Web reading and recovery tests passed.
