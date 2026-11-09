# GET-435 — share a piece of the reading page

Spec: https://linear.app/getyak/issue/GET-435

Keep selection/source/account boundaries. Start with the exact final image; show a live strip of the same excerpt in three themes: Mark (short default), Page (long default), Ink. Content export is a faithful long reading clip; card export composes the same complete text without shrinking it. Collapse font size/spacing and text-language-specific faces under Aa. Brand and QR are off by default; excerpt QR must resolve to a verified original passage, never a gift/download/home page. Whole-book gifting remains a separate explicit-rights action.

Preserve raw style compatibility for chat sharing, source attribution and the existing safe bitmap budget/full-text fallback. Add direct image/full-text copy and retain native sharing. Cache theme renders so choosing a theme is immediate; debounce typography changes rather than render three large images for every slider event.

Verify single/two sentences, about 200 Chinese characters, multiple paragraphs, long attribution, mixed CJK/Latin and Japanese text. Check real font glyphs, exact exported text, content/card geometry, default/explicit QR policies, account changes, selectable-source share flow and native destinations. Independently review before PR and current-head CI/merge; retain actual failures and separate physical/feed acceptance.
