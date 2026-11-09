# Frozen installation for hosted releases

The first requested website deployment of `8b5c82bbe54b89e0abe394c2348986d73c748641`, [dpl_YKoopjSjqGyEeqrx7YACZssmgU5y](https://vercel.com/3293172751nss-1526s-projects/leafhour/YKoopjSjqGyEeqrx7YACZssmgU5y), ended in ERROR after 13m31s. Its existing healthy predecessor continued serving the public domain.

The hosted suite reported 5,282 tests: 5,262 passed, one failed and 19 skipped. The failure was `tests/dependency-licenses.test.mjs:176`: checked-in dependency evidence was reported as `stale`. That assertion printed only the problem code, so it did not establish whether the installed lockfile bytes or the report differed. The unchanged source passes the same check in local validation and the six successful jobs of [main CI 42607681450](https://github.com/getyak/leafhour/actions/runs/42607681450).

The installation log does establish an environment difference: the unbounded `>=22.13.0` engine overrode the project's 24.x setting and selected Node 26.x, while Actions uses Node 22 and `npm ci`. Vercel restored an earlier build cache and used its default dependency installation. Installer-induced lockfile drift is an inference; the failed build did not retain before/after lockfile hashes. No install-script rejection or dependency-license change is inferred from npm's warnings.

## Changes

- Bind the supported engine to `>=22.13.0 <23`, retaining the minimum and matching the verified Node 22 series. Vercel's [version selection](https://github.com/vercel/vercel/blob/main/packages/build-utils/src/fs/node-version.ts) intersects the declared range with supported majors.
- Set the hosted install command to `npm ci --no-audit --no-fund`. The [npm contract](https://docs.npmjs.com/cli/v11/commands/npm-ci/) preserves the project manifests during installation.
- Update the lockfile's root engine and its evidence digest. All 821 third-party package records, versions, integrity values, license records and the 16 reviewed expressions remain identical.
- Keep the complete dependency-evidence assertion. Its failure message now includes up to six problem messages so a later stale result exposes its reason and available lockfile hashes.

The new lockfile digest is `13f2fa561d892eeabf3d899c99b82735b3110eb040b3f26ec188b75dd8ff423e`. The prior deployment's source remains bound to its original `fc1086b08e6412f7f4edd7ebadadd4d88797776733f030c523eb5f9d5e95bacb` input.

## Verification state

The focused dependency-license and iOS release-classification suites passed 77 tests with zero skips. The evidence checker passes, the entire third-party inventory and summary equal the base version, and whitespace checks pass. Independent review found no remaining P0/P1/P2 in this change.

New-head CI, normal merge, the final main's own CI and a new same-source hosted deployment remain required. The next deployment must show the frozen install command, Node 22, a successful hosted suite and the exact public release SHA. An unchanged retry is not recorded as a repair. TestFlight publication remains pending the updated public backend.

This update does not enable GET-314, alter its immutable seed/database/witness, create preview deployments or introduce new credentials. The explicit external deployment receipt is retained separately; its effect on GET-314's future fixed inventory still requires reconciliation before that publisher can be enabled.
