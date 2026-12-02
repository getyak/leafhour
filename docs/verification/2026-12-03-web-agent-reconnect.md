# Recover an Agent reply after reconnecting on Web

When an open conversation is waiting for a result, returning to a visible tab or restoring connectivity checks the account’s saved conversation. The existing receipt validation matches the stored turn to its question. Recovery uses a history read, so a lost response does not cause another model request.

- The focused regression initially failed because the two browser lifecycle events made no history read. It passed after the change, which coalesces concurrent events and skips completed conversations.
- Chromium ran the real chat interface against an isolated fixture that saved an answer, then returned an error to the original send and to the immediate follow-up history read. Toggling the browser offline and online recovered the stored answer, cleared the submitted draft and reenabled the composer. Exactly one question POST and one recovery history GET were recorded.
- All 232 targeted conversation, state, streaming, quote and workspace tests passed.
- The hosted build now loads the chat module from its shared public URL. All 135 follow-up portal bundle and chat tests passed with the existing entry-size limit.
