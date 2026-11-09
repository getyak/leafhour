# GET-276: version progression after a lost publishing runner

The original 0.3.1 (123) release run `42679463211`, source `0ba2c882bf8b337679d9e2e9528263312ea144e4`, lost its hosted runner during the combined upload/confirmation step. GitHub reported `hosted runner lost communication`; job logs were unavailable (404). Archive/sign and local digest checking completed, but the full IPA receipt was never retained. This run remains failed.

The existing read-only reconciliation `42689781046` independently confirmed app `6828101923`, bundle `com.cubxxw.reader`, version `0.3.1`, build `123`, Apple build/upload `5fd1f33a-9221-481d-bae3-77dac3ed62fb`, `COMPLETE / VALID`. Its bounded observation artifact digest and the original plan/CI provenance were verified locally. The separate `verified-apple-version` proof records both artifact edges, rather than claiming an unavailable IPA digest or successful original publication. No additional transport submission occurred.

Read-only TestFlight audit `42690027857` returned `IN_BETA_TESTING` internally and `READY_FOR_BETA_SUBMISSION` externally. These raw states and group relationships do not establish installation or access for a particular tester.

The new preparation path uses this distinct proof only for previous-version validation. Full receipt verification is unchanged. Recovery cannot drive source-equivalence skipping or a same-release exception. It still requires an older valid complete receipt, rejects missing or ambiguous original plans, checks exact identity/state and both archive digests, and compares versions semantically rather than by reconciliation date. Original build 123 is retained without re-archive, re-upload or renumbering.

Local validation and hosted delivery are recorded separately below. The current recovery implementation has not yet been merged or used by a hosted successor release. GET-276 remains open for the original device installation and retained-data update acceptance.

## Local verification

- 267 Node release/prepare/access/signing/build-budget contracts passed, zero skips or failures. Recovery cases include both ZIP digests and allowlisted entries, source/CI/identity mismatches, terminal-original and successful-reconciliation requirements, ambiguous/missing plans, conflicting Apple IDs, semantic ordering and rejection of same-version or source-skip exemptions.
- 326 Python iOS contracts passed. Shell syntax and diff whitespace checks passed. These host checks did not start a Simulator or submit any build.
- The real original plan and reconciliation artifacts were read through the existing authenticated GitHub API and passed the new local validator. The resulting proof has no `ipaSha256` or successful-publication claim. Both artifact SHA-256 digests and original-source CI were checked independently.
- The preceding PR candidate f340b96c passed all six hosted CI jobs on attempt 2. Its first attempt passed the native build and 18 card tests but failed to upload evidence because GitHub ArtifactService timed out; Core executed 478 with 2 optional skips and zero failures. That retry is not evidence for this additional recovery change, which needs its own final-head CI.

Raw local logs and proof are retained outside the source tree. Physical-device installation, tester eligibility, external beta approval and retained-data update acceptance remain unrun.

## Real history inventory correction

The first full-history scan returned no recovery proof: GitHub's workflow `status=success` index omitted completed-success reconciliation `42689781046`, while the unfiltered workflow list and direct run lookup both included it. The evidence selector now enumerates runs without this server-side filter, filters locally, deduplicates IDs and independently rechecks each evidence run. It also refuses truncated artifact inventories before asserting uniqueness. The first unsuccessful lookup and corrected lookup are retained separately; this is a query correction, not permission to trust a failed run.

Two independent reviewers found no confirmed P0/P1/P2 in implementation `36bd83d1`. Both independent reviewers also found no confirmed P0/P1/P2 in the inventory correction `36bd83d1..552c4bac`. The final 267 Node and 326 Python checks passed without skips; an earlier unmatched Python filename filter ran zero tests and was not counted.

The corrected real-history scan made 121 read-only GitHub requests, considered 102 successful release/reconciliation runs and selected exactly original `42679463211` with observation `42689781046`, version 0.3.1 (123). Original plan artifact `13700964481` has archive digest `sha256:3cb33b305059a420df384685ec5ae531ed1975d42b205fb868fb15fa2cdf8d11`; observation artifact `13706765842` has `sha256:7c2a1eeebd17d24ef580441f3d89b9ebeeb4a43c390cafc69de46f4c5c66ae90`. These are JSON archive digests, not an IPA digest. The full-history scan, direct proof validation and synthetic contracts are separate checks.
