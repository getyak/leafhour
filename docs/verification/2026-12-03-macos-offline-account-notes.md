# Mac account notes remain readable offline

After a successful refresh, the Mac reader keeps a copy of the current edition's authored note records in that account's local library. If the network or service is temporarily unavailable, the notes sheet combines that copy with the reader's current local notes and labels the account copy as previously synced. The Retry action requests an updated copy.

All 13 macOS package tests passed. The fixture loaded Web and iPhone notes, closed and reopened the book with the records endpoint returning HTTP 503, then read the same notes from the account cache. The reader location stayed in place. When the endpoint returned HTTP 403, the preview reported the refusal.
