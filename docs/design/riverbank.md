# The public reading room

The page should let someone read a passage before they have to create an
account. Use the same promise in the README, link preview and homepage.

## Reading order

The earlier mobile headline left one character and a full stop on their own
line at 390 pixels. The Web and phone frames repeated the passage, and the
feature list introduced the same demonstration again. Keep the title to two
short lines, let the bookplate run to the edge, then show a single passage.
Keep the source visible while the facing page changes. English starts with
the Tao Te Ching. The Chinese and Japanese editions start with Alice. The
language picker changes the source, question and link as a unit.

Follow the passage with real editions, platform captures, a narrated excerpt,
library ownership, questions and guides. The source repository is linked
beside the license. Keep navigation focused on reading and account access.
Use the native audio and video controls. The short film uses a scripted
answer and opens only on request. A shared film link opens the poster.

## Review

Check the title, artwork edge, source typography, tab labels, book titles,
links, contrast and focus in the four languages. Compare day and night.
Check a narrow phone and a wide display. Disable JavaScript and verify that
the translation, direct reading link, movie file and platform controls still
work. The library should never load the movie or the cover illustration.

Run the local checks with Node 22 and a Playwright installation outside the
shipped runtime.

```sh
npm run build:vercel
node tools/verify-home-story.mjs --local /tmp/leafhour-home
node --test tests/home-*.test.mjs tests/portal-document.test.mjs tests/search-discovery.test.mjs tests/readme-languages.test.mjs
```

Set LEAFHOUR_PLAYWRIGHT_MODULE to the local Playwright entry point when
it is outside the project. The script uses an isolated, anonymous server.
These checks do not measure reading outcomes or sign-ups.
