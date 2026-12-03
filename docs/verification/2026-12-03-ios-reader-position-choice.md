# iPhone resolves position conflicts in the reading page

The reading page offers the cloud and current-device locations when a conflict remains available. The existing reader stays open. Explicit choices identify the exact remote candidate, so the app can continue when a background refresh has cleared only its notice, and reject a candidate whose revision or position changed. Opening without accepting a cloud position keeps an existing choice available. Adopting the cloud coordinate preserves the local recovery checkpoint and keeps the live session's notes, drafts, and preferences.

Verified locally on iPhone 17 Pro Simulator using isolated synthetic books. Cloud choice moved from chapter 1 to chapter 2. Device choice stayed in chapter 1 and the server fixture recorded passage c1-p4 at revision 3 following a write against revision 2. Both UI tests passed. LeafhourCore ran 543 tests with 2 skipped and no failures, including retained opening choices and rejection of a stale candidate.
