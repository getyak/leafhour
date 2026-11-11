# Reduce repeated audio document reads

GET-486: a clean audio-service read fetched the same remote document twice. The second read was neither a lock nor a version fence. The service now returns the first independent snapshot when no recovery is necessary. Each subsequent service call still reads anew.

Expired or orphaned work retains the existing mutation-time state and lease checks, followed by a fresh final read. The lease, provider submission, candidate delivery, cancellation tombstone and shared quota CAS operations are unchanged. Repair or final-read failures propagate instead of returning stale state. This removes one remote audio-document read from a clean access; it does not eliminate other source and permission reads or establish an end-to-end latency target.

Verification: four focused cases cover fresh reads without caching, expired and orphaned repair, renewal or cancellation before the mutation, and repair/read failures. The affected audio-service, durable, boundary and continuity group passes 164 tests, zero failures or skips. Running the same four cases against the original main source `4f8a218ecce259e67c409b93ae0c5164cf4ded51` fails only the clean-read case (two reads versus one); the other three pass. This private negative control redirects static module imports and does not replace the complete domain tests. Independent review found no P0/P1/P2.

The separate Chinese Flash-Lite diagnostic returned an actual 90,624-byte MP3, decoded by CoreAudio to 11.328 seconds, after a 42.473-second provider call scope. That local domain job later reached interrupted status; it was not a product playback pass. Production keeps its existing speech model. Same-source CI, publication, current provider recovery and normal iOS acceptance remain separate work.
