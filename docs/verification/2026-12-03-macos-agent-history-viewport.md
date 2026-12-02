# Mac Agent history stays in place while browsing

Reading older turns pauses following. The Latest action and sending a new question return the reader to the end of the transcript. Incoming answers continue to follow when the reader is already at the end.

The AppKit-hosted conversation on macOS 26 retained the earlier scroll position when a synthetic account turn arrived, preserved the unsent text, returned to the latest turn when sending, and kept the answer in the latest viewport. The local Mac package passed 13 tests. The macOS 14 fallback compiled with the package and was not run on a macOS 14 host.
