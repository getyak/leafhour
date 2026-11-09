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
