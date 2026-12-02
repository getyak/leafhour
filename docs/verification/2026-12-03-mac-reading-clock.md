# Count foreground reading time on Mac

The Mac reader samples the foreground clock once per second, independently of network and playback checkpoints. It pauses when the reading window loses focus and resumes when it becomes active again.

An AppKit test opened a local text and waited without scrolling. The old reader reported zero seconds after seven seconds. The fixed reader recorded at least five seconds, held the time while unfocused, resumed after focus returned, and saved the resulting duration in the local reading ledger. All 11 Mac package tests passed.
