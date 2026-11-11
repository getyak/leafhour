# Alice opening audio sample

This is synthesized English narration of the first prose paragraph in Chapter I
of Lewis Carroll's *Alice's Adventures in Wonderland*. It reuses a previously
prepared Leafhour public-catalog recording; publishing this sample did not
generate speech again.

Text source: [Project Gutenberg ebook 11](https://www.gutenberg.org/ebooks/11).
The original is public domain in the United States. The source ebook retains
the [Project Gutenberg license](https://www.gutenberg.org/policy/license.html);
readers elsewhere should check their local rules. The software's AGPL license
does not change the book's source terms.

The adjacent `alice-opening.json` records the exact public transcript, source
version and passage, synthesized voice/model, checksum, byte count and measured
duration. It contains no account identity, provider request receipt or key.

The homepage's “about 19 seconds” rounds the measured 18.6-second recording.
The MP3 is copied byte-for-byte, without clipping or re-encoding.

## Playback cues

`alice-opening.json` also contains phrase-level playback cues estimated locally
with whisper.cpp 1.9.4, the public `tiny.en-q5_1` model and DTW alignment. These
are phrase cues, not verified word-level alignment. Their concatenated text is
the original transcript; the audio bytes and hash are unchanged. No speech was
regenerated and no account content was sent to an alignment service.
