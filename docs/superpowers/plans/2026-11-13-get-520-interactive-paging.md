# GET-520: finger-driven native paging

The issue asks for pages to follow the finger continuously, remain stationary
when the finger stops, and either finish or return when released. The current
horizontal recognizer only acts on `.ended`.

Keep the mounted native text/PDF reader, its source anchors, selection and
existing committed-turn/restoration paths. Extend the disposable page cover
with a two-phase drag: preview without navigation, then commit once on release.
Use a separate local renderer for the adjacent page; never seek or save the
live reader to manufacture a preview. At chapter/window boundaries, render
only the same bounded text window used by the real reader. PDF previews draw
the actual adjacent PDF page. No model requests or reading-time entries.

Direct manipulation uses a horizontal slide for both animated preferences;
tap-triggered page curl remains native. The `none` preference and Reduce Motion
keep nonanimated navigation. Existing scrolling, links, selection, PDF zoom,
AI pull and bookmark gestures keep their own ownership rules. Cancel on source,
layout, lifecycle or navigation changes. Cancelled/short/reversed gestures do
not change source anchors or translated viewport offsets.

Implementation and verification sequence:

1. Add native regression cases for held drags, cancellation and single commit;
   confirm the old code cannot perform them.
2. Extend gesture events and the existing snapshot cover, then connect text and
   fitted PDF readers with bounded, read-only adjacent-page previews.
3. Check same-page, chapter/window boundaries, selection, navigation cancellation,
   PDF page ownership and disabled animation; run affected Core/App checks and
   the required repository validation. Record actual outcomes separately from
   device acceptance and Apple distribution.
4. Review the final diff, push one PR, follow current CI through normal merge,
   then fast-forward the original checkout to remote main. Preserve unrelated
   worktrees and the failing migration PR's separate operational state.

UIKit reference: [UIViewPropertyAnimator](https://developer.apple.com/documentation/uikit/uiviewpropertyanimator).
