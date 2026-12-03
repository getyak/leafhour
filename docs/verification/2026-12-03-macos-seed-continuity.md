# Mac Seed narration continuity

## Playback design

Mac prepares one upcoming audio window while a verified clip is playing. It reuses that window at the next section, paragraph, or chapter when the source and voice still match. Seeking and pausing cancel obsolete preparation. Changing playback rate changes the time available to prepare the next window and uses the same audio.

New Seed clips can carry word timings. The server matches the complete spoken sequence to the source before storing timings. Mac uses the audio clock for seeking and sentence highlighting. Previously cached clips and syntheses without verifiable alignment keep their existing clip-level position.

The Listen menu offers **Prepare Chapter Audio** when playback is idle or paused. It shows how many paragraphs are ready and can be cancelled. The action uses the selected reading layer, the existing account permissions, and the verified device cache. A translated chapter requires the chosen translations to exist first.

## Mac checks

- A signed local app build opened a public-domain book in an isolated library. Playback controls stayed visible on returning to the bookshelf. **Return to listening** reopened the book at the active text. The playback bar retained its position after pausing.
- A short harness used the Mac playback path with three existing Seed MP3 excerpts, each about 2.7 seconds. An isolated transport supplied a simulated 800 ms preparation delay. At 2× speed the second chapter audio arrived about 2.19 seconds before the preceding chapter finished. Playback callbacks measured 10.8 ms between clips in the first paragraph and 10.3 ms at the chapter transition. These measurements exclude silence in the audio content and do not measure the output device.
- The Mac Swift package passed 51 tests. Focused cases exercised preparation while playing at 2×, cancellation when jumping away, seeking using verified word timing, and explicitly preparing a chapter then replaying it offline. The media fixtures and transport were local.
- Local Node regressions passed 223 checks, including stubbed Seed alignment, existing book audio editions and consumption, and listening queue behavior.

Production consent was off for the test account. The check reused existing audio and exercised provider alignment with fixtures.
