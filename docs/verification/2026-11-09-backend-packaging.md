# Backend packaging verification — 2026-11-09

Related delivery: GET-276. This records target-host packaging checks separately from final-source publication, launchd activation, model calls, Apple processing and physical installation.

## Observed failures and fixes

The documented operator command rejected `--node-sha256`, `--caddy-sha256` and `--manifest-sha256` because its named-option grammar excluded digits. Two real CLI regressions failed before the parser correction. Default dry-run and actual checksum rejection remain enforced.

A real Mac ARM build then reached the artifact verifier and failed on three Node launchers: `npm`, `npx` and `corepack`. The default recursive copy rewrote their relative links into absolute paths referencing the old build directory. All four tree-copy stages now share a fixed exclusive copy operation that preserves internal link text. [Node documents this copy behavior and the verbatim option](https://nodejs.org/docs/latest-v22.x/api/fs.html#fspromisescpsrc-dest-options).

The verifier resolves the selected artifact root before checking internal boundaries, including macOS temporary-directory aliases. The copier resolves and verifies its source root as a directory, so a selected artifact alias produces a real release directory. Existing runtime roots and their parents retain directory identity checks. Absolute links, lexical escape and resolved-path escape remain rejected.

Independent review caught two additional publication failures before landing: precreating the copy destination conflicts with exclusive copy, and copying a root alias as a link can leave a release referring to its old source. The copy primitive now creates each destination itself; source-root resolution and runtime-root checks close the alias case. Parent creation, deployment locks, source checks, digest checks and immutable publication remain in place.

## Local checks

- All 24 macOS operator tests passed on the Apple ARM host. The actual publication fixtures use a fresh temporary home and synthetic files, and do not start services. On other architectures those two fixtures are explicitly skipped.
- The relocation and artifact-root cases initially failed, and the real publication fixture reproduced `ERR_FS_CP_EEXIST` before its fix. The final tests cover moving through each copy stage, deleting old inputs, unchanged source permissions, refusal to overwrite a target, source aliases, existing runtime links, sibling-prefix escape, chained escape and absolute links into the source.
- A real packaging feasibility run built already merged source `b56b12aa` using the copy correction, official Node 22.23.2 and Caddy 2.11.9. Its manifest verified after the temporary builder directory had been removed. Node launchers still resolved within the artifact.
- In a clean environment, both API and Agent modules imported successfully with the packaged Node. The native Canvas binding produced a synthetic 8 by 8 PNG (101 bytes). No account, book, microphone or model request was used.
- The first dependency probe exceeded the install wait while downloading a public SDK component. Its confirmed installer child was stopped and its logs retained. The same official tarball was downloaded in bounded ranges and checked against the lockfile SHA-512 before reuse. That dependency preparation is separate from the source fixes.

The final merged commit still requires its own CI, a fresh immutable package and actual service readback. TestFlight version, integer build, Apple state and installation evidence belong to the release receipt and delivery record.
