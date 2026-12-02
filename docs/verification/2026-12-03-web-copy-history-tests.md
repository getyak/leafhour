# Separate historic copy checks from current source review

The historic copy ledger tests now use a compact projection from the November 23 baseline, with the same pinned predecessor overlays as that baseline. The snapshot covers reviewed keys and their source bindings. The current-source check continues to scan the working tree and requires known changed bindings to reopen. New context changes can remain unresolved.

The baseline was checked in an isolated checkout of `5411cca6`. On the current branch, 93 copy, inventory and lint tests ran with zero failures and 13 skips. The skipped checks require the pinned Vale binary or other explicit fixtures. The approval ledger and individual review evidence retain their original content.
