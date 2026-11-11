# Leafhour App Store artwork · 11 November 2026

English-first artwork built around real native screens. The supplied reader,
Squirrel conversation and library captures set the content direction. The new
series uses one short benefit per frame, a consistent left edge, warm paper and
forest green, and large screen images. Screens are composed deterministically;
book text, buttons and model answers are not redrawn by an image model.

## Sequence

| Frame | Headline | What the screen must establish |
| --- | --- | --- |
| 01 | Your books. Your quiet place. | A personal library and continuation entry |
| 02 | A little more time with a good book. | The actual native reader |
| 03 | Keep the story going. | Reading and listening controls together |
| 04 | Stay curious. Ask Squirrel. | A real question and answer about a public passage |
| 05 | Read across languages. | Original text and an existing translation |

Chinese copy alternatives, reviewed sentence by sentence because they are short:
“把喜欢的书，放在一起。” / “留一点时间，好好读一本书。” /
“读到哪里，也能听到哪里。” / “有疑问，就问松鼠。” / “原文与译文，随时对照。”
These are copy alternatives, not localized native-screen acceptance.

## Output and limits

Open `gallery.html` for a static gallery that also works directly from disk.
The editable `studio.html` is the layout source (serve this directory over local
HTTP for its size selector). Native screens remain separate assets, and
`render.mjs` exports opaque PNGs and checks their dimensions. Output
families are iPhone 1206 × 2622, iPhone large 1320 × 2868, and iPad 13-inch
2064 × 2752. The large iPhone canvas reuses the iPhone 17 Pro source capture;
it is not a separate Pro Max device acceptance. Screens occupy about 61–66%
of the complete canvas. Open the local gallery to compare the sequence at
thumbnail size.

## Capture record

The library, quiet reader, English discussion and parallel-reading iPhone
screens were freshly captured from the compiled native app. The listening
iPhone image is the user's supplied screenshot, preserving its actual text and
playback state. Its build identity was not supplied and is not inferred.
All five iPad screens are fresh iPad Pro 13-inch M5 Simulator captures.
The native source was commit `66b61233`, declaring marketing version 0.6.1;
this local Debug build reports build 1 and no marketing-version string.

Server and native account identity were checked separately on both devices
before using test-account data. Six existing public books were temporarily
favorited for the shelf image, then those temporary favorites were removed
with the domain service's revision check, preserving pre-existing favorites.
No books were added or
removed. The automatic QA monitor was resumed. One new English question about
Alice's opening was sent through the actual native conversation UI; that saved
AI reply remains separate from the question. The parallel screens show cached
Chinese translations. Listening was captured paused on iPad; no new voice
synthesis was requested for this artwork.

The iPad AI image is a cropped detail with larger system text; it excludes
earlier test discussion. The large-text preference was then restored. The
parallel iPad image trims the bottom 72 pixels containing a dismissing sheet
grabber. Other screen/status-bar crops are in `screens.json`; no screenshot
pixels were painted over, no interface text was replaced, and no device
aspect ratio was distorted. `provenance.json` records asset hashes and crops.
`exports/validation.json` records all 15 outputs, dimensions, opacity, title
clearance and screen-area measurements.

Apple's [screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications)
were checked on 11 November 2026. Duo outer/inner artwork requires its own real
capture at 1398 × 2034 / 2007 × 2853 (or landscape reversals). The installed
local Xcode 26.4 and remote Xcode 26.6 have no Duo simulator. Duo slots are
explicitly blocked in the source; they are not filled by stretching an iPhone
or iPad screenshot. Apple's [preparation guide](https://developer.apple.com/iphone-duo/prepare/)
identifies Xcode 27.1's Duo simulator as the native test route.

This delivery prepares artwork. It does not replace App Store Connect media,
submit an app version for review, or establish Duo/physical-device acceptance.
The screenshots show the captured build, whose availability must be reconciled
with the App Store version selected when these assets are uploaded.

Raw captures that expose an account page, unrelated test titles, and execution
logs stay outside the public repository. Exported assets must contain only the
selected public-domain examples and the user's supplied marketing captures.
