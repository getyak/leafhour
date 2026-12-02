# Keep an interrupted Agent reply readable on Mac

If a reply is interrupted after text arrived, the conversation keeps that text under **Partial Reply**. The partial text stays out of follow-up context, answer sources, and Copy Answer. A verified final reply replaces it. Older archives that retained the original pending request treat any streamed text as partial on reopen.

An isolated local transport delivered one streamed sentence fragment before returning an interruption. The earlier build discarded it. The fixed Mac conversation retained it in the transcript and on reopen, with the original request identity intact. A separate recovery test reopened an older archive and replaced its partial text with the matching account receipt. Receipts with changed question text or scope left the original pending request intact. All 15 Mac package tests passed.
