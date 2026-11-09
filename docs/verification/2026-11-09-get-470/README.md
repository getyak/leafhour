# GET-470: quiet latest-position resume

Opening presents an authorized local copy immediately and admits one account/book/version-scoped cloud-position lookup. The later observed checkpoint wins; equal timestamps keep the device. Legacy records without timestamps use a newer valid revision. A known stale revision is rejected. Progress publication remains held until the opening decision is acknowledged.

A substantial accepted change offers a five-second “仍用此设备” undo. The old checkpoint remains in additive recovery storage regardless of the notice. Undo creates a fresh local reading interaction and preserves notes, drafts and preferences. Real navigation, selection (even when cancelled), note/AI/capture entry or a listening seek protects the opening intent. Automatic time estimation does not manufacture a new position timestamp. An active reader never accepts a reconnect jump.

Acknowledgement runs within the existing per-book synchronization queue and patches only progress metadata. Queued work is drained and notes/time remain independent; explicit device-position conflicts cannot block a remote new note.

## Verification

- Final CloudSync suite: 40 tests passed, including readonly opening lookup, stale revisions, ownership loss, explicit CAS choices with remote note import, notes, recovery and reading time.
- Final ReaderSession suite: 26 passed, including cancelled-selection intent protection and automatic-estimate timestamp preservation.
- ReaderOpeningAppTests exercise delayed records without blocking cached/new pages, late local work protection, quiet newest resume and undo preserving a newly added note. Final native regression: 3 passed.
- Independent final review: no remaining confirmed P0/P1/P2; diff whitespace validation passed.

An earlier test run failed old forced-choice expectations and exposed an over-broad explicit-conflict preservation condition; those were corrected and rerun. These are synthetic isolated transports, without user books, paid generation, physical-device synchronization or tester-install evidence. Hosted CI, source merge and Apple processing are reported separately.

The final dynamic-debug-host attempt did not load XCTest and was interrupted after preserving a main-thread sample and test-manager diagnostics. A queued Core attempt also expired waiting for the shared lock. The final Core run passed 26, and a test-only `ENABLE_DEBUG_DYLIB=NO` host build loaded XCTest and passed all 3 opening tests. Neither interrupted nor unrun attempts count as passes. The release project settings are unchanged by this test flag.
