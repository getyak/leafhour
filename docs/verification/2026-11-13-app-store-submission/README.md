# Leafhour 0.8.0 App Store and external TestFlight submission

The owner explicitly requested both external TestFlight publication and a real
App Store update on 13 November 2026. This authorizes these review submissions;
it is separate from the earlier internal-only beta upload.

## Apple readback

| Channel | Exact version/build | Observed state |
| --- | --- | --- |
| Existing internal TestFlight | 0.8.0 (169) | IN_BETA_TESTING |
| Existing Leafhour Public Beta | 0.8.0 (169) | WAITING_FOR_BETA_REVIEW |
| App Store update | 0.8.0 (169) | WAITING_FOR_REVIEW |

The App Store submission was accepted at **2026-11-13 04:49:14 UTC**
(12:49:14 in Asia/Shanghai). Its release option is **AFTER_APPROVAL**.
The currently published 0.1.0 stays available while Apple reviews the update.
These observations establish submission, not approval, installation or public
availability of 0.8.0. GET-528 remains In Progress while the reviews are pending.

The exact existing build is App Store eligible, VALID, unexpired, and has an
exempt-encryption declaration. It was selected in the new 0.8.0 store version.
Source remains `5f541f7816fc617fe1acee7f3d7301ff1de5cb04` from
[PR #416](https://github.com/getyak/leafhour/pull/416). No new archive, signing
resource or binary upload was created. The same verified IPA is used for both
channels. The production origin remains https://leafhour.com on Singapore.

## Listing and review preparation

The update has English release notes for page drags, the listening mini player
and the English, Simplified Chinese and Japanese interface. Books retain their
original language. Existing pricing, territory availability, age rating and
privacy labels were retained. The published privacy label already covers
contact information, user content including audio, user IDs and interaction
data. The public privacy-policy and support URLs remain on leafhour.com.

The existing deterministic artwork was inspected and uploaded as five iPhone
1206 x 2622 images and five iPad 2064 x 2752 images. Each asset reached COMPLETE
with the exact source checksum, and the final five-image sequence for each
family was read back. They depict genuine native captures as documented in
[the artwork provenance](../../design/2026-11-11-app-store/README.md), including
its capture-version and device limits. Only inherited image copies in the new
draft were replaced; the existing live version's assets were preserved.

The designated test workspace was successfully password-authenticated against
production. That temporary session was signed out. Credentials were placed
only in Apple's private review fields, in memory, for the two review channels;
no password, session, token or private reviewer contact enters this record.
Review notes explain optional sign-in, local/offline import, online AI privacy
choices, drag interactions, export and the account-deletion request entry.

The external build was added to the existing Leafhour Public Beta group. Its
public link and audience were retained, with automatic tester notification
already enabled. No new tester was invited and no old build was expired.

## Recovery and remaining acceptance

The frozen local upload receipt remains independent of GitHub Actions. No
replacement successful CI status or successful Actions receipt was created.
All Apple writes had durable intents and were submitted once; uncertain
responses require readback before another mutation. A media-parent preflight
used an unsupported related-resource GET and failed before changing anything;
the documented include relationship was then used for the verified draft.

Private managed evidence retains the intents, allowlisted responses, source
media checksums and fresh independent Apple readback. The concise public
identity/state record is [submission.json](submission.json).

Next observations are Apple's beta decision, App Store decision, actual
public-store version after automatic release, and physical-device installation
with retained reading data. None is asserted here. Do not upload the same build
again or manufacture a second submission while the accepted one is pending.

[GET-528](https://linear.app/getyak/issue/GET-528/publish-leafhour-080-to-testflight-and-the-app-store)
tracks the remaining decisions. The public destinations are the
[App Store](https://apps.apple.com/us/app/leafhour/id6828101923) and the existing
[TestFlight invitation](https://testflight.apple.com/join/b5vYwr4Z).

Official references: [submit an app](https://developer.apple.com/help/app-store-connect/manage-submissions-to-app-review/submit-an-app),
[external beta review](https://developer.apple.com/help/app-store-connect/test-a-beta-version/invite-external-testers/),
[screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications),
and Apple's OpenAPI specification 4.6 linked from the
[API overview](https://developer.apple.com/app-store-connect/api/).
