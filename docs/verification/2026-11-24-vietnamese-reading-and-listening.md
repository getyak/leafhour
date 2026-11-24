# Vietnamese reading and listening on iPhone

## Production reproduction on November 24

The verified test account opened the public Vietnamese edition of Nguyễn Du’s
Truyện Kiều from the production reader API at `c5748a34`. The server identified
the original as `vi`. The first chapter had 100 passages and zero English
translations before the probe. One request for the opening passage with
`sourceLanguage=vi` and `targetLanguage=en` returned HTTP 200. The stable passage
ID and original matched. The response had independent literal and interpretive
English drafts, and a subsequent chapter read returned both saved drafts.

The book audio capability advertised `eleven_v4` and the natural voice list
included Vietnamese support. A single original audio request for the opening
passage returned HTTP 202 and reached a terminal failed state with
`clips[0].error.code=insufficient_credits`. It returned no playable clip.
This path uses the same production provider and quota across languages. The
result says nothing about the pronunciation of newly generated Vietnamese
audio or the availability of already cached clips.

## iPhone changes

- A passage without the selected translation stays readable and selectable as
  original text. A consecutive group shows one translation status and a link
  to the current-page controls. Status text is outside source selection and
  bookmarks. The existing verified visible-page plan and confirmation limit
  an explicit request to that page.
- Vietnamese is recognized as a source for the existing translation targets.
- Listen surfaces the quota error reported for the first unavailable block.
  The system-voice action resumes from the requested sentence on devices with
  a matching voice. Before the first cloud clip plays, a failed request keeps
  the requested position. If a clip plays, the canonical block can still
  report its actual start.

## Local verification

The focused host contract suite passed 87 tests covering interface language,
iOS interaction contracts, translation languages, audio provider and quota.
The macOS AVSpeechSynthesisVoice inventory returned matching voices for
Vietnamese (`vi-VN`), English, Chinese, Japanese, Korean, French, German,
Spanish, Arabic and Thai. The macOS query checks voice selection only.

Swift syntax parsing, localization plist lint and the native vendor check
passed. The Core and iPhone Simulator regressions were queued on the shared
Mac. The new flow and Vietnamese device audio still require native acceptance.
