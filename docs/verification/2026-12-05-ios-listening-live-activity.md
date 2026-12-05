# iPhone listening Live Activity

## Baseline

On an iPhone 15 running iOS 27.2, Leafhour TestFlight 0.16.0 (262) played a public-domain book from the QA library. The Leafhour activity and iOS media activity shared the Dynamic Island. The Leafhour activity contracted to its leaf mark, and the expanded view showed the chapter and two actions.

Pause updated the expanded action to Resume. End removed the system activity. Returning to the app and then to the shelf exposed the old session's Resume listening card. Ending from the in-app listening menu retired that session.

## Behavior exercised by the change

- The compact island prioritizes the pause and preparation states. During output it shows known paragraph progress. The minimal island marks a paused session when another system activity occupies the island.
- The expanded island and Lock Screen show the book, chapter, playback state, and available chapter controls. The buttons apply to the current session token. Choosing a chapter while paused keeps it paused.
- Hide retires the activity for the current session while retaining the system media player and listening position. End also retires the shelf player and its durable resume entry, with the book's listening position saved separately. Natural completion uses the same owner cleanup.
- A card opened from the island returns to the matching live player. Foreground reconciliation removes orphaned activities. Activity creation may wait for an active app, and dismissing a card keeps it dismissed for that session.

## On-device results

The development build ran alongside TestFlight on the same iPhone. It used the existing offline synthetic fixture, 河畔的一天, with three chapters and system speech.

- Home displayed the compact activity during preparation, then the expanded view showed actual listening and paragraph progress. Native media and the Leafhour activity coexisted in the island.
- Pause changed the activity to Paused and exposed Resume. Chapter transport updated the chapter while playback stayed paused, including a verified return from chapter 3 to chapter 2.
- End removed the activity. Reopening the app preserved chapter 2 as the separate listening position. Returning to the shelf showed no listening mini-player. The reading cursor remained in chapter 1.
- The first on-device expanded view clipped the play button's background and exposed a disabled chapter button to accessibility. The corrected background appeared fully rounded on the same device. Unavailable chapter controls now render as icons without a button.
- With playback running and the app showing the shelf, tapping the compact activity opened the listening panel at the active chapter.
- Hide removed the Leafhour activity while the iOS media activity and spoken output continued. The in-app panel reached chapter 3 while playback was active. Natural completion cleared the remaining system media activity and the shelf player.

The signed fixture build used an Apple offline development profile after the device could not contact Apple's online verification service. These checks covered the Dynamic Island and the in-app player. Lock Screen layout and an updated TestFlight build are outside this device run.

## Local checks

Xcode 26.4 built and signed the iPhone app and its embedded widget. On the iOS 26.4 simulator, all 84 tests passed across ListeningSystemControlsTests, ReaderInteractionTests, and ReaderListeningActivityTests. The app and widget localization files passed property-list linting.
