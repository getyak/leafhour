# GET-472: quiet awake reader controls

The awake header uses a regular thin arrow, a smaller secondary chapter label (book title when the chapter is empty), and matching bookmark/menu weights. A light paper gradient replaces the opaque header and divider. Existing 44-point targets and accessibility descriptions remain.

The measured bottom container includes progress and the AI control as well as translation/transport. The body reserves the complete awake control height and the native renderer retains its source anchor through layout. Actual user navigation reveals progress; changing the layout alone does not. Read clears the temporary progress pulse before returning to pure reading.

## Verification

- Final Simulator UI: 3 passed, covering pure reading/rapid contacts, chapter and page-translation controls, and accessibility text size/selection actions.
- Exported awake-toolbar screenshot inspected: subtle chapter/book label, thin icons, paper visible behind the header and final body line above the complete control area.
- Release policy/preparation/package tests: 15 passed. 0.3.1 patch metadata and project versions match the trusted 0.3.0 (122) Apple receipt.
- Independent final review: no remaining confirmed P0/P1/P2. Diff whitespace validation passed.

The first UI run passed 2 and failed 1: collapsing the controls caused layout-driven progress to remain visible. This failed before the rapid contacts, and is not recorded as a double-tap failure. The product correction routes progress through actual navigation and includes all floating controls in measurement; the final 3-test run passed.

Source merge, hosted CI, Apple processing and physical installation remain separate. All screenshots use explicit isolated synthetic text. This task also carries the 0.3.1 release declaration for the GET-470/471/472/473 patch batch; its final main source must include the complete batch before publication.

## Combined patch batch

The final integration includes GET-470, GET-471, GET-473 and the GET-459 journal correction. The complete native App suite executed 558 tests: 553 passed, 5 optional asset/provider-dependent tests skipped, zero failures. The selected 14 UI tests all passed, covering grouped conversation, quiet reading, accessible controls, translation, journal scopes and records, shelf gestures, and actual system speech following across chapters.

The first combined App run exposed seven failed assertions in five existing journal tests. GET-459 corrects the signed-out Web scope and simultaneous local/cloud failure presentation; its fixtures now declare valid platform projections. The final complete run above includes that correction. Interrupted or lock-expired earlier native attempts are not counted as passes. No physical-device or external voice-provider acceptance is inferred from these Simulator results.

Reading and listening both validate a retained listening checkpoint against the current viewport. An accepted newer opening anchor therefore does not restore an older listening checkpoint from a different viewport.


The integration also includes the GET-431 real-position mark transition and the bounded GET-202 first-use copy review. GET-202 remains incomplete: its twenty locale decisions do not represent the remaining catalogue review or the requested two-reader feedback. The complete App/UI suite figures above precede the small GET-431 transition; its targeted verification is recorded in the GET-431 evidence.


The GET-459 standalone hosted run `42652300210` exhausted its 45-minute native job while compiling the second Simulator architecture; no card XCTest assertions ran. Its log shows a successful ARM64 generic build followed by a cold x86_64 app/dependency rebuild on the fixed Intel runner. The integrated workflow now uses the host Simulator architecture in both steps, retaining the same test selection, timeout, artifact capture and final gate. This is a code correction requiring fresh final-head CI, not a successful retry of that cancelled run. Local impact/gate tests passed 4/4; workflow lint and hosted results remain separate. GET-314's hourly publisher stays disabled as required by its existing handoff.

Coverage change: the fixed Intel PR runner now validates x86_64 Simulator only; the redundant ARM64 Simulator compile is removed. The local native verification used ARM64, and the independent Release workflow still archives for generic physical iOS. These are separate evidence states.
