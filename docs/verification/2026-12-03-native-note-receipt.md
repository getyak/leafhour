# iPhone and Mac verify saved note receipts

A pending native note matches the saved record by book, edition, ID, passage, authorship, body and the submitted quotation before it is marked synced. Reconnecting can confirm an exact saved record without posting the original note again. A conflicting or unconfirmed record leaves the local text and its pending status intact.

The first synchronization test had the fixture retain the note and return HTTP 503. The next synchronization confirmed the saved note with one total POST. A second test returned HTTP 201 with different text, then offered the same record on pull. The local note stayed unchanged and pending. The standalone shared Swift suite passed 537 tests with two skips, and the Mac package passed 13 tests including saving a real note model through the account fixture.
