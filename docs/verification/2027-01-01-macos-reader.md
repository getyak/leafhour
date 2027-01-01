# Mac reading room verification

On January 1, 2027, the native reading room was exercised on Apple silicon using an isolated local library with the bundled public-domain Alice edition. No account or user book was needed.

| Exercise | Observed result |
| --- | --- |
| Change Scroll to Pages, use the arrow keys and both outer margins | The text advanced and returned. Moving between chapters displayed the destination chapter's page count in each direction. |
| Open Parallel and Two Columns, drag the gap from 50% to 62% and double-click | Both columns reflowed, the chapter page count changed and the split returned to 50%. The next turn advanced the pair. |
| Select Focus, then Down and Right | The focused passage and sentence changed. |
| Enable immersive reading, reopen the book and use Shift–Command–I | The local preference persisted and the toolbar could be restored. |

The Mac test suite also hosts a real reader window with synthetic bilingual text, advances a page, narrows and restores the window, then goes back to check continuity. The pagination fixtures cover Markdown, emoji, combining marks, asymmetric translations, stacked and side-by-side text, and continuation into the next column. Input tests feed movement phases and momentum to the gesture recognizer.

The physical trackpad, VoiceOver, online narration and signed-in sync were outside this local exercise. The slide and fade transitions respect Reduce Motion. Sentence pairing uses ordinal positions only when sentence counts agree.
