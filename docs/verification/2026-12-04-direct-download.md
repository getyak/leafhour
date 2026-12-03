# Direct Leafhour downloads

The download page shows one primary action for the current platform. Mac links to the versioned disk image, Apple mobile devices link to the App Store and other devices can open the Web app. The other platform links remain visible and the secondary connections sit under More options. The `#downloads`, `#macos`, `#ios`, and `#web` fragments remain usable on the localized pages.

- A Node 22 Web build, the public build audit and 17 focused tests passed.
- Chrome verified Mac, iPad and Windows platform selection, the direct iOS fragment, responsive sizing and the More options disclosure.
- The 0.1.0 disk image contains an Apple silicon release build from `f8dd814fdeea0d949f571ebbe3b1221bed99dee5`. Developer ID signatures verified on the app and the disk image. Distribution checks are recorded with the GitHub release.

## Platform visibility

The updated page keeps macOS, iOS / iPadOS and Web in a stable order, with an explicit label and action for each. Device detection changes the accent on the preferred action. Chrome showed all three labels and buttons in the first view at 1,440, 390 and 320 pixels. Windows and the direct iOS fragment selected the intended actions, and the dark appearance rendered without overflow. The Mac action started downloading the same public `Leafhour.dmg` from GitHub, and all four locales retained their three actions. The 17 focused tests, hosted build and public artifact check passed.
