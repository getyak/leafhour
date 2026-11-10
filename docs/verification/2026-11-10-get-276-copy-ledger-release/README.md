# Host copy ledger and native release scope

The main CI for PR #377 (`01289f75d25f1b4e328a3ab856de2dd16bdb30a5`, run `42723561785`) passed all six jobs. The following automatic Release iOS run `42726773593` failed in preparation with “Record the trusted previous marketing version and semantic change type before release”. Its archive/upload job was skipped. Production run `42726773437` succeeded and explicitly reported that no publication was requested. The original release failure remains a failure.

The actual complete GitHub comparison from trusted Apple 0.3.2 (125) source `399294dca366be660199010969cfd7fbbe5f329d` to this merge contains 211 files and matches the local Git path inventory. The only previously unclassified input is `scripts/copy-ledger.mjs`. This host-side editorial-evidence helper is not executed or bundled by the Xcode project, Swift packages, archive, signing, IPA verification or upload graph.

The classifier now recognizes this exact file as host-only. It does not exempt its directory or neighboring scripts. Unknown inputs, native product changes, both sides of a rename, incomplete comparisons, trusted-receipt provenance and semantic version advancement retain their existing checks. No release version or build number is changed or reserved.

A read-only replay of the actual comparison changes the decision from release-relevant (naming this exact helper) to non-binary. This replay is not a new CI result, an upload, or proof that the corrected automatic workflow has run. The public JSON records the exact source IDs and result; raw API metadata and original workflow logs remain in the local task evidence.

Validation:

- Focused classifier and real `prepare()` tests: 132 passed, zero failed or skipped.
- Broader six-file host release/version/receipt test run: 153 passed, zero failed or skipped.
- The new regression proves that an unchanged native product skips preparation before requiring a new version, while adding native product code still rejects the stale semantic predecessor and creates no archive plan. Neighboring unknown scripts and renaming an archive helper into the host-ledger path stay release-relevant.
- Two independent code reviews found no remaining P0/P1/P2. They inspected the actual archive graph and guard preservation; agent reviews are not human acceptance.

The corrected source still needs its own applicable PR CI, normal merge, same-source main CI, and an actual automatic Release iOS decision. GET-276 remains open for its original physical-device and tester acceptance. GET-314's website publication hold remains unchanged.
