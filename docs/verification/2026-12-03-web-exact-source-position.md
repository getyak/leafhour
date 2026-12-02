# Web resume at the original source position

The hosted reader uses a same-edition source character offset when the original passage is visible and its displayed text matches the stored original. Existing progress records and other reading modes continue to restore using the saved paragraph position. An explicit Agent citation opens its own anchor, including when the citation and saved position belong to the same passage.

Verified locally on 2026-12-03:

- The reader entry, pagination, and page interaction suites passed 97 tests. Coverage includes a coordinate after an emoji, scroll and page geometry, and fallback for an invalid coordinate or different displayed text.
- The hosted build succeeded. Against the built assets in Chromium, a synthetic native checkpoint placed the expected source line 24 px from the viewport top at both 1280 px and 390 px widths. Opening a citation for the same passage placed the paragraph at the citation's 160 px inset on the 390 px viewport.
- The browser used a temporary synthetic book and account behind the local reader service.
