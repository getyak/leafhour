# Recover a saved iOS Agent reply from history

Returning to the foreground with an unsettled, already-dispatched conversation checks saved history. A terminal result clears the pending state when the account, conversation path, request ID, original question, passage, edition and submitted references match. A conflicting entry leaves the original turn and later draft intact. Recovery reads history without submitting another request.

- Two regressions initially failed. A valid completed result left Retry visible, and a different question with the same ID replaced the local turn. The repaired routing suite confirmed both cases and verified the later draft after reopening.
- All 41 targeted iOS app tests passed. Two iPhone 17 Pro simulator UI tests passed. In the reconnect test, the synthetic service stored the answer and returned an error. Leaving and reactivating the app restored the answer, cleared Retry, and avoided the fixture’s duplicate-submission response.
- Verification used the isolated DEBUG app and a synthetic account. Production and physical-device verification remain pending.
