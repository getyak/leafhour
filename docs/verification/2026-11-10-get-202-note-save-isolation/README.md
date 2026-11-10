# Keep note-save results with their annotation

Saving a note in annotation A and opening annotation B could show A’s late success or failure on B. Finishing A could also disable an empty editor with a still-pending B submission. Returning to A while its save remained in flight incorrectly called the request unconfirmed. The controller now tracks the submitted annotation key, preserves unrelated drafts and messages, and computes retry availability from the currently open annotation.

Independent review also reproduced a second boundary: a fresh records readback could already contain the exact saved note while the original POST later failed. Receipt adoption now accepts that existing record only when its ID, text and passage match the pending submission. Unrelated records leave the original retry payload intact. Account/source epochs, composition and newer draft protection remain enforced. No catalogue text, paid generation, record identity or persistence format changes.

Validation before and after syncing main `117b26aaafd8ff7757cd51517b9020652cf13cf5`:

- Actual DOM/controller tests: 38 passed, zero failed or skipped. Four A/B and pending-editor regressions failed before the original fix. Two exact-readback/newer-draft cases then reproduced the independent review finding before its correction; three mismatched receipt cases remain negative controls.
- Broader annotation, highlight, note-draft, quote/scope and copy-ledger/inventory suite with the real pinned Vale CLI: 295 passed, zero failed or skipped. The initial invocation passed 294 and skipped the explicit pinned-Vale integration because its CLI path was absent; that invocation remains separately recorded.
- The final combined 30-file annotation and release-scope suite passed 488 tests, zero failures or skips, after retaining PR #379’s exact host-only copy-ledger rule. The generated copy inventory was refreshed for the changed controller source; no editorial records were admitted.
- Full hosted build passed: 53 bundled portal modules, 375,562 bytes. This is local build evidence, not deployment or native acceptance.
- Independent final review found no remaining P0/P1/P2 and exercised original-thread results, another thread’s draft, exact readback, IME and account changes. The original review finding remains in local task evidence.

All inputs are synthetic fixtures. Tests assert actual UI state, storage and API payload identity; they perform no real account or provider writes. Current commit PR/main CI, merge and any publication must be read back separately. GET-202 remains open for the complete editorial audit and original acceptance requirements.
