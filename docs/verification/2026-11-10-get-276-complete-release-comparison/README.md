# Prove complete release differences beyond the compare file limit

GitHub’s commit comparison returns at most 300 changed files. The original native-release classifier correctly refuses to infer a complete inventory at that boundary. As web-copy evidence accumulates after the last trusted Apple receipt, that conservative boundary would require a native release even when the native archive is unchanged. The limit is retained for comparison-file evidence.

At the boundary, automatic preparation can now use its existing read-only GitHub client to fetch the exact trusted-receipt commit and current-main commit, followed by their full recursive trees. Both commit identities, the comparison’s base/merge-base and the base tree must agree. Every tree must explicitly be non-truncated and fit the finite API resource limits. Paths, parents, duplicate entries, modes and types are validated, and each directory’s Git object SHA is recomputed up to the commit-bound root. An omitted entry cannot pass merely by claiming the old root SHA.

The two complete leaf inventories are compared by path, mode, type and object SHA. Moves become a deletion plus an addition, preserving both native endpoints. A changed symlink, submodule or file mode remains release-relevant before any non-binary path rule. Exact reviewed Release-equivalent pairs retain their existing baseline file read and fixed blob checks. The new tree helper is an exact decision-only path; no directory-wide exemption is added. An unavailable, truncated or inconsistent proof stops preparation without an archive plan.

Trusted Apple receipts, version-only recovery, current-main/same-source CI identity, manual release semantics, semantic version progression, archive, signing, upload and Apple processing are unchanged. No token, permission, provider, version, build reservation or deployment entry is added.

Validation:

- Seven-file affected host suite: 191 passed, zero failures or skips, including actual prepare with a stale version: 301 web files skip; mixed native files still fail the version guard; unavailable or damaged tree proof creates no plan.
- After main sync, the combined 30-file annotation/release suite passed 488 tests, zero failures or skips. This includes PR #379’s two additional host-only copy-ledger regressions.
- Synthetic tree fixtures are generated and sorted by real Git `mktree` in isolated temporary repositories. Negative controls cover missing leaves/directories, duplicate and invalid paths, wrong identities, truncation, Git modes/types, both rename directions, file/directory replacement, resource limits and reviewed-pair provenance.
- The initial existing test run passed 129 and failed one old expectation that the 300-file boundary should publish without proof. That expectation is replaced with an explicit unavailable-proof error/no-plan assertion; the original run is retained separately.
- A read-only real API replay from trusted receipt source `399294dca366be660199010969cfd7fbbe5f329d` to PR #379 head `b22ea02a6a20e56c56b02b8ca4c8ef7a442479ef` verifies both complete trees and exactly matches all 295 local Git raw endpoint differences, including modes and both object IDs. This snapshot does not claim the later PR head or automatic release has already passed.

Current-source independent final reviews, PR/main CI, normal merge and the actual automatic release decision are recorded separately. GET-276 remains open for its original physical-device/TestFlight/tester acceptance; website publication remains on hold.

References: [GitHub compare](https://docs.github.com/en/rest/commits/commits#compare-two-commits), [GitHub tree API](https://docs.github.com/en/rest/git/trees#get-a-tree), [Git tree object format](https://git-scm.com/book/en/v2/Git-Internals-Git-Objects).
