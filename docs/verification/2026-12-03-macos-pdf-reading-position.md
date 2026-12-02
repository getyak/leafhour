# Mac keeps the visible place in an original PDF

The Mac PDF reader records the visible vertical page coordinate after user scrolling. Reopening lays out PDFKit before aligning the same page coordinate. A new navigation or scroll invalidates any deferred alignment. Quarter-turn pages continue to use their page location.

An AppKit-hosted PDFKit reader advanced inside the first page of a synthetic two-page PDF. The test drove the actual scroll view, delivered a live-scroll notification, flushed the visible coordinate to the device store, and reopened the page within the measured tolerance. The standalone Mac package passed 11 tests. The coordinate was verified locally on Mac.
