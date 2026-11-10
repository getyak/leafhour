# Privacy web verification

Implemented four authored locale policies and the existing Settings → Data privacy group. Existing group/switch/confirmation primitives are reused. Three permissions are independent, owner scoped, fail closed during account changes and reload, and saved through the shared API. Deletion is a manual request with an explicit confirmation and receipt, never an erased-success message.

First-use handling retries only the server's pre-operation 428 refusal, after an explicit feature choice and fresh identity checks. It preserves other grant values from a fresh read, serializes consent interactions, checks cancellation/current owner before resubmitting, and does not retry arbitrary failures. Ordinary messages remain send-to-submit. There has been no live account write or deletion verification.

Chinese policy prose was extracted from HTML before the usable text-only scan. Original HTML scans included markup false positives and are not counted. Text-only before/after metrics are retained. Review found required provider/data enumerations, no rhetorical renaming or conclusion-colon changes, and no safe wording edits necessary; before and after are identical. Simplified Chinese semantic candidate review is retained; Traditional Chinese was reviewed sentence by sentence against the same facts. Technical identifiers, URLs and provider names were preserved.

Focused automated checks: account-privacy-web and library-profile-shell cover owner changes, sibling grants, decline, failed persistence and no replay after uncertain failures. Billing-build checks all locales' current date, processor/card boundary and local policy links. These are implementation tests, not visual or device acceptance. No screenshot-based visual acceptance is claimed.

## Integration review and runtime evidence

An independent review found and the implementation corrected: stale cross-device saves restoring revoked sibling scopes (stateVersion CAS), queued executor work retaining stale permission (dispatch authority recheck), and explicit pre-dispatch privacy rejection poisoning OCR/cover/audio uncertainty fences (preflight plus closed rejected-submission markers). Genuine uncertain network submissions retain their prior recovery protections. All model/provider disclosures include the configured supported categories; production vendor settings/retention were not inspected or assumed.

A Playwright session used only the disposable local `privacy-browser-synthetic` identity, with all model services disabled. It verified independent toggle saves and revocation, cancellation without a deletion request, confirmed deletion initiation, persistence of the exact receipt after reload, and disabled AI controls for a pending request. Desktop 1280×900 and mobile 390×844 screenshots are included. This is rendered web evidence, not production, human or physical-device acceptance. The fixture intentionally lacked auth activity refresh and a complete service-worker setup; corresponding 503 console entries were fixture limitations, not claimed as successful checks. No real account, book, model call or deletion was used.

Native simulator compilation and the core privacy tests passed. App test execution did not start because the Simulator launcher failed with NSMachErrorDomain -308; no runtime or device acceptance is claimed. No iOS marketing version/build identity was reserved and no binary was uploaded.

Manual deletion is initiated entirely inside the app/web settings. It creates a durable 30-day target and operator queue; actual removal, financial exceptions, backup reconciliation and completion notification remain an operator procedure. Evidence-aware operator closeout is not exposed as a public endpoint. Apple provider token revocation is specifically unresolved: current authentication retains Supabase sessions, not Apple provider tokens. See the operations runbook rather than assuming upstream revocation exists.

Existing iOS clients may need to grant the new permissions through web Settings → Data before their old AI requests can proceed; they cannot bypass hosted consent. New native settings require installing a separately released build.

## Validation results before PR

- 148 passed / 1 expected skip across privacy, deletion, HTTP, web, billing-policy, copy-ledger, cover, book-audio and OCR tests.
- 53 passed in the follow-up OCR shared-quota, guide lifecycle, reader build and rejection-recovery regressions. Recognition quota is still reserved atomically once at explicit per-book consent after checking account permission; a known pre-dispatch privacy rejection releases an unused reservation.
- 6 passed in serialized local-instance/restart and packaged PDF tests; 13 portal/static/bundle tests passed. These repeat the tests that timed out under the earlier concurrent full run.
- Four native core privacy tests passed; native app and test targets compiled. No simulator app test execution or physical-device acceptance is claimed.
- Hosted build and public release allowlist checks passed. The full local run completed before final fixes with 18 failures and 5 cancellations: obsolete public allowlist/header assertions and OCR quota issues have since been corrected and rechecked. Resource-sensitive package/launcher/local-instance tests required serial repeats. macOS publisher tests observed the actual less-than-15-GiB stop condition (`Mac ARM publication keeps a relative runtime link after its staged artifact is removed`; `Mac ARM publication rejects an existing runtime symlink without changing its external target`). No disk threshold or CI failure is bypassed. Exact PR CI remains the merge gate; a full local green suite is not claimed here.

## Copy export follow-up

The first PR run exposed a stale static-literal admission for the removed English privacy-page return action. Its original decision is preserved in `static-literal-retirement.json`. The replacement “Open data settings” action was independently source-inspected and explicitly admitted with its own value and source hashes; it opens the existing Data panel without granting AI permission or submitting deletion. The policy body and shared navigation are not implicitly admitted. The three generated copy inventories were regenerated and two consecutive exports are byte-identical.

The pinned Vale 3.24.0 and textlint 15.8.0 checks pass with zero new errors, 353 retained existing-debt alerts, 2,303 warnings and no stale debt or allowance bindings. Canary checks pass. Copy inventory/ledger tests report 57 passed and one expected skip. The first native CI job failed fetching the repository because GitHub DNS/network access failed before compilation; it is not a native test result. The next exact-commit CI run remains required.
