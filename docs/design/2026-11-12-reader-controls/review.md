# Design verification

This is a proposed Web-reader design and a static interactive prototype.
Production reader/audio code, sessions and account data were not changed.
Playback states and time values are examples; no audio or model service is used.

## Evidence

- Leafhour baseline: `843dacdd2b80ad50b6e6e761cc6bf04a91ba6e7a`.
- The installed CrommaCode 0.2.8 executable still matches the November 11 study's
  SHA-256. Existing observed screens were reused; tool-event/audio synchronization
  and private source implementation were not newly established.
- A separate read-only audit traced actual Leafhour labels, restore, per-clip
  time, queue growth, pause/stop, follow, voice and immersive behavior. The design
  distinguishes these observations from proposed new behavior.

## Rendered prototype checks

| Viewport / appearance | Result |
| --- | --- |
| 390 x 844 / paper | Passed |
| 360 x 780 / paper | Passed |
| 390 x 844 / night | Passed |
| 1440 x 1000 / paper | Passed |
| Direct offline HTML file | Passed |

Checks used existing Chrome/Playwright. After a browser connector became
available, it also rendered the final board and captured `board.png` at
1600 x 1230. The rendered compact/expanded/immersive board was visually reviewed.
The compact surface measures 122px on mobile and 124px on desktop.

Verified in the design: silent restore omits unknown time; expansion has one
player; collapse preserves playback state; stop removes the compact player;
source return collapses controls and focuses the original paragraph; speed and
font controls work; immersion retains active pause and omits silent restoration;
Escape restores controls; no horizontal overflow, page exceptions or requests to
external services occurred. Reduced-motion contexts were used.

The uncertainty regressions cover disabled skipping and immediate voice change,
preserving unresolved state through stop/reopen, and reaching the original
details from immersion. Candidate voice selection does not change the current
voice; explicit preparation keeps that identity until a simulated ready event.
The time slider has a 44px hit area. Standard narration remains an example option;
production options must come from actual capabilities.

## Corrections and limits

The initial night check found a theme selector matching both the HTML root and
the intended buttons. The prototype and check now scope it to buttons. A first
browser capture also requested a missing favicon; an inline empty icon removed
that request. Original failed check logs are retained outside the repository.

Independent review found uncertainty bypasses, premature candidate identity,
missing prototype disclosure on mobile, the standard option omission and the
small seek target. Those were corrected and the final browser checks passed.
The final focused review found no remaining blockers among those issues.
This is not a report of production audio, Safari, screen-reader or physical
iPhone acceptance. AI keyboard coordination and the proposed explicit voice
replacement still need application implementation and separate verification.

The Chinese design explanation was detected, minimally edited and checked
again. Semantic candidate labels and the comparison report are retained locally;
actual UI groups, source facts and scope boundaries were preserved.
