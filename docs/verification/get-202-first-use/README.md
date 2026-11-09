# GET-202: first-use privacy copy review

Source inspected: public main `f62cc564985ccdfc777bef95f0f0dde5305b669b`. This batch reviews five existing labels in all four locales. Product wording, translation dispatch, fees, private-note boundaries and lint debt are unchanged.

The explanation is opened by an explicit paragraph translation before dispatch. Its acknowledgement is scoped to account, book, original version and disclosure policy. Cancel returns to reading; opening Privacy details does not acknowledge translation. The review binds both `translation-first-use.mjs` and its actual trigger in `reader-translation.js`.

Each title, scope explanation, accept action, cancel action and privacy link has an individual record in `copy-decisions.json`. English and Japanese were independently reviewed using those languages; Simplified and Traditional Chinese were inspected against the same behavior. All twenty values are preserved. B class records the privacy explanation's first-use placement, and does not declare a new lint violation or grant a waiver. These are agent decisions, not feedback from native-speaking readers.

Fresh inventory before this addition: 2,516 catalogue keys, 7 reviewed keys / 2,509 unreviewed; 10,064 locale values, 28 reviewed / 10,036 unknown. After this addition: 12 reviewed keys / 2,504 unreviewed; 48 reviewed values / 10,016 unknown. Old source/context drift remains reopened; the historical 2,226-key denominator is not reused.

No browser copy was changed and no new visual or nontechnical-reader acceptance is claimed. The broad task still requires review of the remaining catalogue and static literals, actual page/state comparisons, and the explicitly requested feedback from two nontechnical readers. No unknown entry is promoted in bulk.

Validation: 41 inventory/ledger tests passed, zero skipped, including the real pinned Vale T1/clean control. The current relative-path export succeeded. The first local export used an unsupported absolute output path and failed while writing its execution receipt; the relative build/copy export succeeded. The original 92-row registry assertion correctly failed when twenty new decisions were added. Its update preserves the original 92 historical bindings and validates the twenty new trigger-bound decisions separately.

Independent review found no confirmed P0/P1/P2. Two exports matched byte-for-byte across the three generated inventory files, manifest and four locale corpora. The local full-corpus Japanese lint was not run because this worktree has no textlint executable; no dependency was installed and no product/corpus text was changed. Current-head CI must supply its own required tool checks.
