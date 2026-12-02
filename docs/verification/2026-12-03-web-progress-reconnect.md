# Web reading position after reconnect

The signed-in reader retries a retained position during foreground refresh or after reopening. It reuses the original reading checkpoint after confirming that its book edition and base revision still match the server. The existing recovery choice remains available when the server has a newer position. A queued save from a new gesture takes priority.

- A browser session on the isolated local server scrolled in chapter 2 of Alice. Its first position save returned HTTP 503 and the server showed no position. After reconnect and reload, the next save reached revision 1 without another reading gesture. The server receipt matched the original passage, raw and relative offsets, and observation time.
- All 108 targeted Web tests passed under Node 22. The hosted Web build passed.
- This check used a synthetic account and the bundled public-domain text. Production was not changed.
