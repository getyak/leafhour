# Weak-network resume benchmark tools

These tools exercise the production `LeafhourCore` offline-save path with a
deterministic 12 MiB synthetic archive, a 3 Mbps / 150 ms RTT shaping proxy, and
real process termination. They are isolated test tooling; no account credentials
or real books are used.

## Fixture

`fixture.mjs` builds a 144-chapter book whose gzip archive is exactly
12,582,912 bytes (12 × 1 MiB parts) and whose `/reading?chapterOnly=1` response
for the target chapter is below 128 KiB (125,890 bytes). It also serves
`/chapters/<id>`, `/native-copy`, `/native-copy/part`, and
`/native-copy/verify` with `partHashes` in the public plan.

## Probe

`tools/weak-network-probe` is a small SwiftPM executable depending on
`apps/ios/LeafhourCore`.

- `download`: seeds a chapter copy plus note/draft/anchor, starts or resumes a
  durable `OfflineBookSaves` job using `NativeCopyChunkStore`, and writes a
  completion JSON once the verified package is published and state is reread
  from a fresh `OfflineLibrary` actor.
- `open`: times the production chapter-opening path
  (`openingReadingCopy → importCloud → readingOpening → ReaderSession` with a
  prepared `ReadingTextWindow`) for cold open and cached reopen. Reopen
  iterations use no network requests. This is the Core text-ready boundary; it
  does not include the SwiftUI/UIKit draw-to-screen frame.

Build for macOS:

```sh
swift build --package-path tools/weak-network-probe --scratch-path /tmp/leafhour-probe-mac
```

Build for iOS Simulator (CLI executable run via `simctl spawn`):

```sh
swift build --package-path tools/weak-network-probe \
  --scratch-path /tmp/leafhour-probe-ios \
  --triple arm64-apple-ios17.0-simulator \
  --sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)"
```

## Fault injection

`verify.mjs` starts the fixture server and a per-run proxy that:

1. delays every response by 150 ms and paces response bodies at 375,000 B/s
   (3,000,000 bits/s);
2. counts only `/native-copy/part` body bytes and, when the cumulative total
   reaches 25%, 50%, or 90% of the archive, marks the run, invokes the host
   callback, blackholes the proxy, and destroys the active response;
3. the host reads the probe PID from `--pidfile`, sends `SIGKILL` to the actual
   probe process, keeps the proxy offline for one second, then restores it and
   relaunches the probe without `--start` so it must resume the durable pending
   job and verified chunks from the same account root;
4. records per-attempt:
   - archive part bytes and offsets,
   - all response body bytes by category (control JSON is reported separately),
   - completion/full-book/note/draft/anchor/pending-cleared checks,
   - duplicate bytes (`totalArchiveBytes - plan.compressedBytes`).

Run 30 runs per platform (3 breakpoints × 10 runs):

```sh
node tools/weak-network/verify.mjs --platform mac --binary /tmp/leafhour-probe-mac/out/Products/Debug/weak-network-probe --workdir /tmp/leafhour-bench-mac --runs 10 --concurrency 5
node tools/weak-network/verify.mjs --platform ios --sim booted --binary /tmp/leafhour-probe-ios/out/Products/Debug-iphonesimulator/weak-network-probe --workdir /tmp/leafhour-bench-ios --runs 10 --concurrency 5
```

Outputs `ledger-<platform>.json` and `ledger-<platform>.csv` under the work
directory. Each row is one run; `extraArchiveBytes` must be ≤1,048,576.

Open/reopen measurements (20 iterations each by default):

```sh
node tools/weak-network/open-benchmark.mjs --platform mac --binary /tmp/leafhour-probe-mac/out/Products/Debug/weak-network-probe --workdir /tmp/leafhour-open-mac
node tools/weak-network/open-benchmark.mjs --platform ios --sim booted --binary /tmp/leafhour-probe-ios/out/Products/Debug-iphonesimulator/weak-network-probe --workdir /tmp/leafhour-open-ios
```

The proxy enforces zero `/native-copy` requests during chapter open and checks
the fixture's target chapter response against 128 KiB.
