# A listening passage on the Leafhour homepage

The user asked to bring the recently implemented book-audio experience into the official website and improve its presentation, delegating the visual choices. Preserve the existing editorial typography, quiet paper palette, real product captures, and multilingual public shell.

## Approach

Use an existing, checksummed Alice recording as a short, anonymous listening sample. Replace the generic continuity illustration with a useful listening section: a restrained book cover, the actual English transcript, and native audio controls. Point the secondary hero action and listening capability to it. This keeps the page length close to its current size and gives the visitor something real to try. A new standalone audio landing page would separate listening from reading; extra decorative waveforms would explain less than the actual recording.

The audio uses `controls` and `preload="none"`, without autoplay, authentication, provider requests, or generated speech on the public page. JavaScript only pauses the preview when the page is hidden, left, or disposed. Browser controls remain usable if enhancement code is unavailable. Display the source and synthesized-narration label. Do not fake word timing or show a browser system voice as the product voice.

Show the four catalog books with verified complete English opening chapters; do not label incomplete Walden audio ready. Explain preparation and reuse in a compact FAQ. Keep original, literal translation, interpretation and missing-translation states understandable near the reading example. Do not imply cross-device position synchronization, fully translated books, or unlimited generation.

## Verification and delivery

Check all four authored locales, keyboard and no-JavaScript playback, reduced motion, paper/night appearance, 390/768/1440 widths, and actual sample loading/playback/pause/error behavior. The public page must not boot private controllers or fetch media before interaction. Run affected homepage/public-build/copy/release checks, review the complete branch, then follow the authorized PR workflow. Preserve the existing publication boundary: a merge is not production deployment.
