# GET-460 — a cover-led library

**Spec:** https://linear.app/getyak/issue/GET-460
**Goal:** Transparent root controls above book content, an uncluttered cover grid, and clear completed-book marks.

- Keep the native tab bar and pager, keyboard ownership and accessibility. Extend page drawing behind the bar while reserving safe content space; use public transparent appearance and icon selection instead of a solid selection background.
- Default tiles show cover/title/author. Remove normal status captions, download checkmarks and permanent more buttons. Keep long-press actions, selection mode and exceptional download progress.
- Finished books get a quiet cover leaf. Continue Reading remains the primary in-progress signal; no inferred completion/progress is introduced.
- Add a Favorites filter using the existing account-scoped pin collection and persistence; labels become 收藏, internal compatibility keys and order remain intact. Preserve existing reading/finished/downloaded/archive filters.
- Test portrait/landscape drawing, keyboard contraction/restoration, safe action space, favorite/account separation, cover actions and actual shelf screenshots; review before PR/CI/normal merge.
