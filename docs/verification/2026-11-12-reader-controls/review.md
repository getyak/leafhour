# Final review dispositions

A fresh read-only whole-branch review requested changes before merge. The
executor addressed all five important findings in one fix pass, with follow-up
regressions and browser verification; there was no second approval claim.

| Finding | Disposition and evidence |
| --- | --- |
| Ending silent restore reset its saved seconds | `remember` requires a loaded current source. Ending the untouched 17-second restore preserves 17 seconds; normal end saves the current loaded position. |
| Next-time preference changed an ongoing legacy batch | A continuous flow captures its voice and engine. A preference change to Kore followed by the next batch still submits Puck for both batches. Explicit replacement keeps the previous voice identity until `playing`. |
| Unknown outcomes escaped through other commands | Uncertain state is separate from the visible player, survives end/reopen, blocks new preparation and clip stepping, and shares the controller check with system media handlers. Reconciliation retains the original job/session or idempotency key. Cached current output can resume without renewing uncertain work. |
| Media ticks destroyed a selected quote and repeated status announcements | Only clip/state changes update cached label descriptors. Media ticks update the clock. A real Chromium selection and the original text node survive ticks; duplicate visual status was removed while retaining its live announcement. |
| Browser play rejection remained labelled as preparation | A rejected play command revokes desired playback and displays a known output failure with a retryable play action. A pending legacy clip separately retains a revocable preparation intent. |

The reviewer declined to judge physical iPhone/Safari keyboard behavior, actual
system remote hardware, voice quality, provider billing and production delivery.
Those limits remain explicit in the verification record. The local browser
checks use real HTML media events with a synthetic silent WAV; they do not stand
in for physical sound acceptance.

The existing failed first test runs and failed browser attempts are retained in
the local implementation output. Later browser checks use actual readiness
conditions instead of waiting for every background request to become idle.

Historical copy contexts are fixed to the real predecessor. Existing source
wording and approval history were preserved; newly drifted context was not
silently labelled as human reviewed.
