# Operational diagnostics and reading analysis

Leafhour uses a first-party collection boundary. Browsers never load a recorder, PostHog browser SDK, or third-party analytics script. The backend forwards only validated metadata to Sentry and PostHog. All vendor forwarding is disabled unless `LEAFHOUR_OBSERVABILITY_ENABLED=true` and the corresponding protected configuration is present.

## Configuration

Set `SENTRY_DSN`, `POSTHOG_PROJECT_KEY`, `POSTHOG_HOST` (the documented regional ingestion origin), and a separate random `OBSERVABILITY_ID_SECRET` in the deployment secret store. Never commit values. `VERCEL_GIT_COMMIT_SHA` identifies a production release. The account identifier sent to PostHog is a keyed digest, not an email or raw account ID; it is pseudonymous and is still personal analytics data. Rotating the digest secret breaks cross-release retention continuity.

The account's usage-analysis switch defaults off. Diagnostic collection has a separate switch. A server-only system fault path reports pre-authentication and initialization 5xx failures to Sentry with no account/actor identifier. It is controlled by the global integration flag and is never exposed as a browser endpoint. Personal diagnostic forwarding remains separately opt-in. Existing reading progress, notes and user-managed timers are independent of these switches and continue working when telemetry is disabled. Events waiting for delivery are checked against current consent again. Browser events cannot impersonate reserved server outcomes. Each account is limited to 30 accepted events per rolling minute and 256 per rolling day; accepted event UUIDs remain deduplicated for 24 hours. System fault budgets are per running process (5/minute and 100/day), not a distributed global limit. Self-hosted and local instances default to sending nothing.

## Data allowed to leave

Only closed event names, random event/operation UUIDs, canonical time, deployed source commit, enumerated page/stage/outcome/error category, HTTP status, and bounded durations. Server-generated environment/synthetic classification cannot be overwritten by a browser. No book or passage IDs, book titles, selected text, original/translated content, annotations, questions/answers, raw exceptions, arbitrary URLs, network bodies, IP, cookies, email, authorization or download tokens leave through this integration. The Sentry client has default instrumentation disabled and reconstructs safe events before sending. Request failures retain a category and operation ID, not raw request context.

Receiver settings must also prevent enrichment. PostHog receives `$ip: null`
and `$geoip_disable: true`; keep replay off, autocapture opted out and IP
anonymization on. Sentry can derive the sending server's location even when IP
storage is disabled. In this project's advanced data scrubbing, apply an
`anything` rule with `redaction.method: remove` to `user.geo` and `user.geo.**`,
while retaining the existing default and IP scrubbers. The
[project API's `relayPiiConfig`](https://docs.sentry.io/api/projects/update-a-project/)
replaces that configuration, so preserve any existing rules when adding it.
Verify a newly indexed synthetic event has no geographic fields; old events do
not prove the new receiver policy.

Product-event v1 covers the signed-in web reader. Native iOS frontend visibility/interaction events are not added by this release; shared backend fault outcomes can still be observed under the account diagnostic setting. Do not interpret the web cohort as all-platform retention.

## Dashboard definitions

- **故障**: diagnostic trends by event name, stage and release; Sentry issue view for safe error categories. Only unexpected server/reader faults count. Cancellation and ordinary validation/authentication failures do not become fault alerts.
- **首次阅读**: sequential `library_opened` → `reader_open_requested` → `reader_content_visible`, with unique actors, sample counts and a bounded conversion window. The opening event means the current reader document observed after its initial consent check; it is timestamped then rather than backdated to navigation. A later opt-in does not reconstruct prior actions. Public catalogue browsing and private import are not conflated into an upload requirement.
- **回来续读**: first `reader_active` to a subsequent `reader_active` within seven days, plus actual `reader_resume_result` outcome. `reader_active` is a foreground interaction proxy and does not prove understanding. Initial content visibility is not proof that delayed saved-position restoration succeeded. A saved target that cannot yet be observed remains pending; absence of a confirmed outcome is unknown, never a guessed success or failure.

The immutable VPS release is tagged as production. Its read-only candidate is tagged as preview. Production views exclude synthetic events and verification accounts. Consent-off visitors and missed delivery are outside observed samples; absence of an event alone does not prove abandonment. No synthetic adoption history is generated to fill dashboards. Fresh retention cohorts require real elapsed time.

Companion generation reports a server-only `companion_failed` outcome at the
`companion` stage after an unexpected failed result is persisted, including when
the request returns HTTP 200. A random run receipt deduplicates the attempt and
the trusted request operation ID correlates it without exporting book, passage
or turn identifiers. Silence, successful messages, ordinary admission limits,
source invalidation and cancelled/revoked work are excluded. Authorization is
checked again even after a provider rejects. Callback rejection or a stalled
receiver does not change the saved companion result. Browser ingestion cannot
claim this event or stage. Both fault charts include the same diagnostic event
set; first-reading and return-reading definitions retain their existing scope.
The service's own generation deadline persists a timeout failure; an earlier
user cancellation retains its cancelled state and produces no fault event.
This remains best-effort diagnostics and does not reconstruct a process killed
before it could persist an outcome.

## Operations

Use the random operation ID to correlate a browser diagnostic and its domain request. Telemetry transport is bounded and fails independently of the reader. This is best-effort delivery, not a transactional audit log; it does not replace authorization or financial records. Existing Vercel/Supabase logs remain platform-owned. No new log-drain subscription is required.

Retention target for raw observability events is 30 days where provider configuration permits. Do not promise automatic expiry unless vendor settings have been read back. Account deletion requires removing its pseudonymous analytics actor separately from reader backup deletion. Export/delete/access authorization audits remain in the existing application boundary; diagnostic ingestion never grants access to user books or notes.

## Management and verification

`tools/configure-observability.mjs` creates or updates named PostHog dashboards from definitions, using an external management credential only at execution time. Runtime ingestion keys cannot read analytics or administer the vendor. Dashboard URLs and ingestion configuration belong in the authorized Notion service records; management credentials do not.

Verification requires secret-sentinel transport tests, default/withdrawn consent, account isolation, test-account exclusion, deduplication, body/rate limits, vendor failure isolation, meaningful browser timing, full project build/tests, actual vendor receipt and matching-commit production smoke evidence. Never equate configured projects or local tests with accepted production delivery.

Primary references: [Sentry data filtering](https://docs.sentry.io/platforms/javascript/data-management/sensitive-data/), [PostHog capture API](https://posthog.com/docs/api/capture), [PostHog dashboards API](https://posthog.com/docs/api/dashboards), [Vercel background work](https://vercel.com/docs/functions/functions-api-reference/vercel-functions-package).

## Langfuse Cloud Agent traces

The hosted reading Agent exports one OTLP trace with model and tool
observations, timing, outcome, provider-reported usage, and the deployed
revision. The Web and native apps share the hosted runtime. The request
operation ID links the chat trace to the existing Sentry and PostHog
diagnostics. History compaction runs separately under the same operation ID.
Tracing is best effort and does not control the reading request. There is a
bounded number of observations and concurrent sends per process.

Set `LANGFUSE_BASE_URL`, `LANGFUSE_PUBLIC_KEY`, and `LANGFUSE_SECRET_KEY` in
the production secret environment. Use the Cloud project's exact regional
origin. Verify a synthetic Agent run in the Cloud UI or observations API,
including a generation, a tool, and the expected release. Disable export by
removing the credentials at the next configuration deployment.
[Langfuse OTLP format](https://langfuse.com/integrations/native/opentelemetry).

For hosted accounts only, `LEAFHOUR_LANGFUSE_CONTENT_ENABLED=true` exposes
a separate, default-off switch in Web **Settings → Data**. Current reading
AI consent is a prerequisite. Enabling the switch allows future conversations
with a validated, saved answer to export bounded excerpts of the submitted
question, saved answer, and original passages returned by the context and chapter
tools. Full tool payloads, entire books, historic conversation context, and
tool results from account history, preferences, and web search are outside
this scope. The server checks consent again immediately before export. Native
clients use the same account setting for hosted conversations.

Before enabling the switch in production, review the Cloud project access
rules and retention, and exercise an account trace deletion with synthetic
data. Turning the switch off stops future content export. Existing content
can be removed through the account team's manual deletion process, using the
Langfuse User ID derived as `HMAC-SHA256(OBSERVABILITY_ID_SECRET,
'langfuse-agent:' + accountId)` in hex. Verify the matching traces are gone
before closing a deletion request. Preserve old keys securely for deletions
after rotation. The Cloud plan's visible data window alone does not verify
erasure. Do not promote private user traces into datasets.
[Langfuse deletion](https://langfuse.com/docs/administration/data-deletion).
