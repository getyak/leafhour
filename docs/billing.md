# Reading subscriptions and embedded Creem checkout

## Current public beta

`READER_USAGE_POLICY=beta` is the default. Reading and user-triggered AI have no reading-point debit, owner/day allocation or model-cost admission cap. Provider call counts, actual reported tokens, rated costs and unknown outcomes use the existing reader-document CAS store, independently of commercial-schema activation; beta usage never creates a financial operation and cannot be backcharged. Authentication, source permissions, selected context, cancellation, idempotency, actual context/output capacity and in-flight capacity still apply.

New point checkout is unavailable during beta. Existing balances, payment records, subscriptions, webhook processing and billing-management access remain intact. Existing renewal schedules are not automatically cancelled; an owner can manage those through the existing billing portal. The paid rules below describe the retained metered mode and historical records, not beta usage.


Leafhour has free reading, a US$5 monthly subscription delivering 100 points per successful monthly payment, and a US$50 yearly subscription delivering 1,200 points upfront per successful yearly payment. Annual pricing saves US$10 against twelve monthly payments; it is charged as one US$50 payment, not twelve installments. One-time top-ups were retired on October 22, 2026; existing orders, delivered points and refund/reconciliation facts are retained. When a trial campaign is active, an eligible verified account receives one grant. The default grant is 10 trial points. Purchased points accumulate without expiry. Subscribers may stop future renewals in Creem's authenticated customer portal without losing delivered points. There is no automatic top-up or unlimited AI entitlement. A new single-passage dual translation costs 1 point; an explicit reading conversation or selected-text annotation costs 4 points. One point is 1,000,000 integer units. Money is stored as integer currency minor units. Products use USD with tax shown separately at checkout.

Reading saved text, notes, layout changes, revisiting results and export stay free. Billing is off by default. Self-hosting does not require Creem; the operator supplies its own model service. Automatic companion messages and other automatic generation use separate sponsored budgets and never borrow purchased points. Existing model, concurrency and bounded-context limits still apply.

## Offer and benefits

The subscription covers metered AI assistance: book-focused reading questions and selected-text explanations cost 4 points, and a new single-passage translation with independent literal/interpretive Chinese versions costs 1 point. It does not promise unlimited generation, whole-book translation, other target languages, OCR or audio allowances. Interface languages are English, Simplified Chinese, Traditional Chinese and Japanese. Reading, notes, saved results, layout controls, export and self-hosting remain free; language support is not an exclusive paid entitlement.

The public catalog exposes `reading_monthly_100` and `reading_yearly_1200`, with independent product/schema availability. A customer may have only one nonterminal subscription or pending subscription checkout across both plans. New one-time checkout is rejected before a supplier request or order mutation. Public historical order views do not expose a resumable payment URL for retired products; their stored checkout facts remain intact for reconciliation. Historical payment, refund, dispute and reconciliation records continue to use their original immutable owner/product/order bindings; removing old sale configuration must not invalidate their fulfillment. No existing financial rows are deleted or relabeled.

## Price-page checkout

The public page has three quiet cards: free, monthly and yearly. Paid controls remain disabled until the catalog confirms the individual offer is available. Loading announces its progress; an unavailable offer labels its button accordingly in all four languages and links its accessible description to the page status. A fresh available catalog restores the original monthly/yearly action. Paid buttons create an owner-bound session only after an explicit choice. A guest signs in in the same page; the chosen plan survives successful authentication. The official [Creem embed loader](https://docs.creem.io/features/checkout/embedded-checkout) opens the card form in an overlay. The complete callback closes the overlay and cancels its return-page navigation. Only a fresh server reconciliation of the matching local order, with verified payment, can continue to the reading room. Provider order IDs and redirect URLs are never used as entitlement authority. A slow confirmation stays on the price page with an explicit confirmation action.

The ledger remains an account-history/management destination, not a purchase step. Historical pending monthly/yearly orders can resume in-place; retired one-time orders cannot reopen checkout. Owner changes immediately clear the selected plan, close any payment overlay and discard stale results, including during login and private-response reconciliation. Frozen accounts cannot start a new checkout; v3 additionally enforces this inside the account-row lock.

Payment script and frame permissions are limited to price/billing pages in self-hosted HTTP headers and Vercel static headers. Other pages retain their existing restrictions. The official loader is fetched only after a user choice and a successful server checkout response; card fields are hosted by Creem. A local provider callback cannot grant points.

## Configuration and activation

Use server environment variables or deployment Secrets. Never put credentials in browser assets, documents or version control.

| Variable | Purpose |
| --- | --- |
| `READER_BILLING_ENABLED` | Exact `true` enables the billing runtime. Default is disabled. |
| `READER_BILLING_CHECKOUT_ENABLED` | Set to `false` to stop new checkout sessions while retaining the ledger, rechecks and signed payment processing. Defaults to `true` for previously configured deployments. |
| `CREEM_MODE` | `test` or `live`; never share products, event IDs or ledger rows across modes. |
| `CREEM_API_KEY` | Server-only API key for the selected environment. |
| `CREEM_WEBHOOK_SECRET` | Server-only secret for raw-byte HMAC verification. |
| `CREEM_PRODUCT_READING_MONTHLY_100` | The US$5 / 100-point monthly product, `recurring` and `every-month`. Requires schema v2 or newer. |
| `CREEM_PRODUCT_READING_YEARLY_1200` | The US$50 / 1,200-point yearly product, `recurring` and `every-year`. Requires schema v3. |
| `CREEM_REVIEW_DISCOUNT_IDS` | Optional comma-separated approved 100% review-discount IDs. Free review orders are tracked separately from real sales. |
| `SUPABASE_URL`, `SUPABASE_SECRET_KEY` | Dedicated relational store through the service-only PostgREST RPC. |
| `READER_BILLING_SCHEMA_VERIFIED` | Set to exact `true` for live operation only after the SQL prerequisite below has been independently executed and reviewed. This flag itself is not verification evidence. |
| `READER_BILLING_ADMIN_USER_IDS` | Comma-separated trusted Auth user IDs permitted to read operator summaries. Emails are not authorization IDs. |
| `READER_BILLING_TRIAL_POINTS_PER_ACCOUNT` | One promotional grant per eligible verified account. Defaults to 10 points. Zero pauses new grants. Account balances already granted stay available. |
| `READER_BILLING_TRIAL_BUDGET_POINTS` | Nonnegative integer total trial-campaign budget, in points. The runtime defaults to 0, including live mode. |
| `READER_PUBLIC_ORIGIN` | Trusted browser origin and purchase-return origin, normally `https://leafhour.com`. |

An eligible verified account receives the configured trial grant automatically when opening billing or submitting its first authorized AI quote, using the idempotent trial POST/command and fresh server-side email verification. Account GET never grants points. Already claimed trials are never replenished. An exhausted campaign does not prevent spending purchased points. The trial campaign has a database-wide, environment-specific atomic budget. The budget is cumulative across the ledger environment. New grants require enough remaining points for the entire per-account grant. Beta routes preserve existing account history and block new trial claims, paid quotes and checkout.

When commercial billing is requested but its configuration or durable store is unavailable, financial mutations and paid generation fail closed. Saved reading and export remain available. The catalog reports the unavailable state, and the account purchase control remains disabled. A local persistent JSON reference is suitable for isolated test mode only and is never accepted for live accounting.

### Operator setup sequence

1. Use the existing linked Leafhour Vercel project and Supabase project. Retain unrelated variables and data. Set Creem credentials in protected server variables, never in chat, source files or browser JavaScript. Use `CREEM_MODE=test` for sandbox acceptance first.
2. Run `node tools/configure-billing.mjs --check` in that protected environment. This inventories required variable names and verifies any configured products without supplier writes. It does not attest schema, webhook delivery, real payment or Production acceptance. The local development `.env` is separate from Vercel's variables; absent local credentials do not establish that hosted credentials are missing.
3. Create/select the intended monthly and yearly products with the exact settings above. `node tools/configure-billing.mjs --create-products` creates only missing approved monthly/yearly products with stable idempotency keys and prints their non-secret IDs. It validates every existing product before any create and does not overwrite existing products, persist credentials, enable billing or charge customers. Set the corresponding IDs in `CREEM_PRODUCT_READING_MONTHLY_100` and `CREEM_PRODUCT_READING_YEARLY_1200`. At least one configured product is required; each offer is independently validated. Retired one-time configuration is neither required nor created. A partial provider outage is retried with the same idempotency keys.
4. Apply and validate the three migrations below in order for both offers. Configure the endpoint `https://leafhour.com/api/webhooks/creem` with the same environment's secret and supported events. The official Creem dashboard exposes webhook settings; ensure the endpoint points to the released application that includes all three billing migrations and subscription handlers.
5. Set `READER_PUBLIC_ORIGIN=https://leafhour.com` and an explicit finite `READER_BILLING_TRIAL_BUDGET_POINTS` (proposed 10000). Set `READER_BILLING_ADMIN_USER_IDS` only from real Supabase Auth IDs. For persistent acceptance data, resolve the designated `test@cubxxw.com` account from current Auth; never use a guessed ID.
6. Complete sandbox checkout, initial and repeated notifications, monthly and annual renewals, cancellation/portal, insufficient points and refund/dispute acceptance. Verify `/api/billing/catalog` reports each intended product available; check `/billing` and authorized `/admin/billing`. A browser success redirect alone must never mint points.
7. After real isolated SQL validation and provider acceptance, set `READER_BILLING_SCHEMA_VERIFIED=true` and `READER_BILLING_ENABLED=true` with the matching live credentials/product IDs. Publish through main's Production workflow and accept the same released commit. Do not copy sandbox credits or events to live. A real cash purchase/refund is a separate explicit financial action, not something the configuration helper performs.

As of this continuation on 2026-10-21, the user reports completing provider verification. This session has no current local Creem/Supabase billing credentials, cannot reach the Vercel configuration API through the configured proxy, and GitHub branch creation still returns integration HTTP 403. No hosted settings, database schema or live payment state have therefore been changed here. This is an access/configuration distinction, not a request to repeat merchant verification.

## SQL prerequisite: isolated validation before hosted migration

Apply `supabase/migrations/202610210001_credit_billing.sql` and then `supabase/migrations/202610210002_reading_subscriptions.sql`. Add `supabase/migrations/202610220001_yearly_reading_subscriptions.sql` for annual subscriptions. The v3 migration extends the same account-row signup lock across monthly/yearly, saves each new order's billing period, and keeps existing rows unchanged. Monthly remains compatible with v2; annual checkout fails closed before order/provider mutation until v3 is ready. The first creates the credit ledger; the additive second migration adds owner-bound subscriptions, unique transaction/period identities and an RPC wrapper around the original financial implementation. They do not migrate book content or modify reading records. Existing ledger lots and cash/refund facts are preserved.

Do not apply it to a real hosted database merely because adapter tests pass. First run the executable SQL fixture against a disposable PostgreSQL instance and review the resulting evidence:

```sh
LEAFHOUR_TEST_PG_BIN=/path/to/postgres/bin node --test tests/billing-postgres.test.mjs
LEAFHOUR_TEST_PG_BIN=/path/to/postgres/bin node --test tests/billing-subscriptions-postgres.test.mjs
```

The test initializes a fresh temporary cluster, uses Unix sockets with TCP listening disabled, creates isolated `anon`, `authenticated` and `service_role` roles, applies the migration, executes `tests/fixtures/billing-postgres.sql`, and races two reservation processes against one balance. It never reads database connection variables or connects to an existing database. A skipped integration test means SQL execution has **not** been verified.

Historical result: in the 2026-10-21 implementation environment, PostgreSQL 14.15 `initdb` failed before server startup: `could not create shared memory segment: Operation not permitted`, at `shmget(..., size=56, ...)`. A Unix-only server could not start because initialization did not complete. The migration and SQL fixture were **not executed** in that sandbox. No real migration, customer data, purchase or refund was used to test this feature. That historical sandbox result is superseded by the isolated execution below; it never established hosted migration readiness.

On October 22, 2026, both fixture suites executed successfully in disposable PostgreSQL 14.15 clusters, including concurrent credit reservations and monthly signup. The test helpers now discover native tools through `pg_config`, and CI requires those tools before financial tests. The hosted database has not been migrated. See [local recovery verification](verification/2026-10-22-local-git-recovery.md).

After successful isolated runs, review all three migrations and apply them through the operator's normal database migration process. The service role must retain its intended RLS bypass capability. Anonymous and authenticated roles cannot read financial tables or execute the RPC or helpers. The public RPC is `reader_billing_command(command_name text, command_payload jsonb)`; only the service role may call it. The second migration reports schema version 2. Live monthly configuration rejects schema version 1. Readiness confirms the deployed interface, while operator evidence confirms its validation.

## Checkout, notifications and reconciliation

The sole active sale product must use `recurring` / `every-month`, no trial period, no variable pricing and no metered extras. Product validation accepts Creem's documented explicit null for no trial. Its ordinary paid invoice may explicitly report `refunded_amount:null`; only a verified `paid` invoice interprets that as no refund. Missing fields, missing tax/discount facts and null refund amounts on refunded/disputed invoices remain unverified.

`checkout.completed` binds a subscription to its original owner/order/customer. The immutable checkout transaction, when supplied, and `subscription.paid` share the same transaction identity. Each successfully paid cycle creates exactly one ordinary purchase order and lot, so refunds/disputes retain the original ledger behavior. Lifecycle events never create points. A bound subscription marked `expired` still blocks another monthly signup because Creem may retry its payment; only supplier-confirmed `canceled` releases that lock. See the [official expired-event semantics](https://docs.creem.io/code/webhooks#subscriptionexpired). Signed paid notifications use their original transaction ID even when the current subscription snapshot has advanced. The browser cannot choose a customer ID for the portal; the server resolves it from the signed-in owner's subscription. The portal accepts Creem's `/my-orders/` links. The `/test/my-orders/login/<token>` path is available only in test mode, with the same HTTPS and exact-host checks on the server and in the browser.

Subscribe the endpoint to `checkout.completed`, `refund.created`, `dispute.created`, `subscription.paid`, `subscription.active`, `subscription.canceled`, `subscription.scheduled_cancel`, `subscription.past_due`, `subscription.unpaid`, `subscription.expired`, `subscription.update`, `subscription.trialing` and `subscription.paused` where available. Use the same environment's signing secret. Out-of-order initial notifications wait for a binding instead of guessing from a customer's email.

Create the intended monthly/yearly recurring products with their configured amounts, billing periods, currency and tax treatment. Use separate test/live credentials, webhook secrets and product IDs. Configure the raw notification URL as `/api/webhooks/creem`; its Vercel entry is `api/creem-webhook.js`. Notifications have a 256 KiB bound and must preserve the original bytes. The server verifies the `creem-signature` HMAC before parsing JSON.

Before allowing checkout, the server retrieves the configured Creem product and checks its environment, plan price (US$5 or US$50), USD currency, active status, exclusive tax treatment, official `recurring` billing type and matching `every-month`/`every-year` period. Public readiness caches verified product facts for five minutes; checkout forces fresh verification. A local owner-bound intent exists before requesting checkout. An atomic checkout claim prevents another process from creating a second checkout after an ambiguous supplier timeout. Repeating a purchase intent returns the same local order. A return-page query string never grants credits. Signed notifications and authenticated supplier reconciliation must match the local owner, product, checkout/order IDs, mode, amount, discount, currency and tax breakdown. Missing financial facts remain unverified rather than becoming zero.

Payment event IDs and provider order IDs are unique within their environment. Replays do not grant a second lot. Full review discounts require explicit allowlisting and are recorded as review grants with zero cash sales. A refund that arrives before payment records a monotonic revocation; a late success can grant only the remaining rights. Cumulative partial refunds round revoked integer units upward. Refunds cancel affected active holds before reclaiming available rights. Already spent exposure freezes new paid work without making available balances negative. Disputes keep the account frozen pending operator reconciliation; this implementation provides no automatic unfreeze or automatic cash-refund endpoint.

## Successful-service consumption and recovery

The owner session, authorized source version and bounded input are resolved by the existing reading services. A server-created quote fixes the feature, unit price, scope hash and expiry. One quote authorizes one operation; a new attempt after cancellation or terminal failure needs a new quote. The same idempotency key with changed inputs is rejected.

Reservation locks the account row and allocates trial units first, followed by purchase/review lots in FIFO order. Only the worker that atomically changes `reserved` to `running` receives `executionClaimed: true`. Other workers cannot dispatch another supplier request for that operation. Fencing tokens bind the completion, settlement and cancellation to the reservation.

Save and validate the owner/source-bound result in its existing content store before recording a small completion receipt. The receipt contains references, never reading text. Settlement atomically changes held units into consumption. Publication acknowledgment removes delivered operations from recovery. Recovery inspects persisted state and saved results, never dispatches a model to recreate an already saved answer. Account billing reads run bounded recovery. There is no unattended recovery schedule in this release; operational recovery and real provider acceptance remain activation gates. Native conversation/annotation leases expire after 90 seconds; abandoned pre-dispatch holds and fenced translations can recover after 15 minutes. Failed, cancelled, source-changed, invalid or undelivered work releases its hold; supplier costs may still exist and remain recorded. A later delivery failure reverses the original settled consumption once. The ledger separately records the units actually restored to the available balance; refunded rights never reappear. Reversing undelivered work reduces its order's refund exposure and can clear a freeze caused solely by that exposure. A dispute or another order's outstanding exposure keeps the account frozen.

Old MCP read grants do not obtain spending authority. Automatic tasks do not inherit a user's purchased balance. Billing does not change the existing rules for private notes, author text, draft status or background reading time.

## APIs and pages

| Route | Boundary |
| --- | --- |
| `GET /api/billing/catalog` | Public current availability, product and prices; no account data. |
| `GET /api/billing/account`, `/entries`, `/orders` | Current server-session owner only; statement pagination is bounded to 100 rows. |
| `GET /api/billing/subscriptions` | Current owner's subscription references and status; customer identity is not returned. |
| `POST /api/billing/portal` | Exact `{subscriptionId}` body, current owner and trusted Origin; resolves customer on the server. |
| `POST /api/billing/trial` | Explicit claim, verified email and finite campaign budget. |
| `POST /api/billing/checkouts`, `/quotes` | Current owner header and exact trusted Origin; strict request fields. |
| `GET /api/billing/orders/:id?reconcile=1` | Owner-bound order lookup with supplier reconciliation where supported. |
| `GET /api/admin/billing/summary?from=...&to=...` | Explicit administrator Auth user ID; half-open UTC range, at most 366 days. |
| `POST /api/webhooks/creem` | No browser session; raw signed supplier bytes required. |

`/billing` and `/admin/billing` are private, noindex shells that load authorized data at runtime. Pricing, terms and refunds are public at `/en`, `/zh-hans`, `/zh-hant` and `/ja`; `/pricing`, `/terms` and `/refunds` alias the English documents. Static pages start with payments unavailable and request the actual runtime catalog. They never infer readiness from build-time environment variables.

## Usage and financial interpretation

Provider attempts are separate from customer points. Each dispatched attempt is durably recorded with its stable ID before the supplier request, with unknown usage until the one-time completion update. Attempt IDs deduplicate reported usage; failed, retried, nested and sponsored calls remain visible. Input, cache-read, cache-write and output counts are disjoint. Missing usage is unknown, not zero, and is never replaced with a byte-count estimate. Reports show unknown-cost calls and coverage limits; they do not claim exact profit.

The beta admin summary includes `translationProviderOutcomes` for the selected time range. It counts beta provider receipts by status or a fixed failure reason, such as `rate_limited`, `unavailable`, `network`, `timeout`, or `client_aborted`. `completed` means DeepSeek returned an intact response envelope. The app can still reject the translation inside it. The separate `translationDelivery` counters cover cached results, cancellations, provider or format failures, metering failures, saved results, failed saves, and saves whose commit could not be confirmed. These best-effort counts use UTC hour buckets for the last seven days, including the current hour. The response shows the rounded range and its retention boundary. Delivery counts contain only hourly totals and include retries that reached the translation service. `translationDelivery: null` indicates that the delivery summary is unavailable.

Cash sale and refund facts have immutable timestamps and currency amounts. Reports use the selected half-open event-time window, not an order's original creation date or its present cumulative refund total. Net sales exclude collected tax; refunds, point grants/consumption and provider cost estimates are separate facts. Currencies are not silently added together. Provider-reported usage priced at a documented rate is a usage estimate until reconciled with an actual supplier invoice. Prepaid unused rights are not automatically recognized as accounting revenue.

Operator reports omit reading text, questions, answers and private notes. Creem receives the facts needed for checkout, not uploaded books. Leafhour stores payment references rather than full card data. Financial retention and account/reading-data deletion are handled separately as explained in the four localized privacy notices.

Verification levels remain distinct: reference-store tests, HTTP/adapter tests, executed SQL/concurrency, real Creem sandbox, real model usage, operator configuration, production deployment and actual payment fulfillment. Completing one level does not establish the next. Real payment or refund validation requires a separately authorized amount and action.

## English review form drafts and submission status

Use the actual operator name, legal status and tax residence from your own account. The text below describes the product and intended hosted offering; it does not claim that live billing has already passed verification.

**About you or your business / Business description**

Leafhour is an open-source reading application for readers who want to work closely with books and long-form texts. It combines original text, separately saved literal and interpretive Chinese translations, reading questions, selected-text explanations, and private notes. The project supports local use and self-hosting under AGPL-3.0. The official hosted service is designed to offer optional, prepaid AI processing while keeping reading, personal notes, saved results, and data export available without a subscription.

**Product and platform details**

Leafhour is a web application at https://leafhour.com. Registered readers can keep a private reading library, upload material they are entitled to process, and explicitly request paragraph translations or book-focused AI explanations. New verified accounts receive 10 trial points once, subject to campaign availability. Readers can subscribe for US$5 per month to receive 100 points after each successful monthly payment. Applicable tax is shown at checkout. Points accumulate without expiry; subscribers can cancel future renewals through the customer portal while keeping delivered points. A newly generated dual translation costs 1 point; a reading question or selected-text AI annotation costs 4 points. Processing is bounded to authorized book context. Automatic book-specific reading prompts are separately funded by the operator. The integration uses Creem-hosted checkout and server-verified fulfillment. Live payments remain disabled until database, checkout, fulfillment, and production verification are complete.

**Readiness is not approval.** The official [Creem account review checklist](https://docs.creem.io/merchant-of-record/account-reviews/account-reviews), checked October 21, 2026, requires a production-ready accessible product, visible pricing and legal pages, accurate claims, and a reachable branded support email. It lists generative AI among restricted products subject to extra verification and AI companion or relationship chatbots among prohibited products. Leafhour's automatic prompts are bounded to current and prior visible book context; describing that accurately does not establish how Creem will classify the feature. Ask Creem to assess the actual reading workflow before accepting live payments if that classification is uncertain. No review submission or provider approval has been performed here. The support address appears in the product, but its deliverability has not been tested in this implementation session.

## December 2026 pilot and distribution design

### First paid offer

Start with the existing US$5 monthly plan and 100 points per successful renewal. Use the public-domain sample reader as the entry from GitHub and the website. The default ten-point grant is a compatibility setting. The founding-reader proposal below uses a larger configured allowance and a finite campaign budget. One monthly grant covers up to 100 paragraph translations or 25 questions at current rates, with mixed use drawing from the same balance. Set a pilot budget and compare renewals, paid usage, supplier invoices and payment fees before offering an annual plan or changing the allowance.

The offer covers new hosted reading assistance. Local reading, self-hosting, basic reading and notes, saved results and exporting or restoring the library remain available. Keep the existing point balance after cancellation. Larger cloud libraries and premium audio are candidates for a later service tier. Publish those benefits once the server can enforce the promised storage or audio allowance and give users a clear path to retain and export their files.

A deliberate generation action shows its cost. An insufficient-balance reply restores the original draft and links to the billing page in a separate tab. The reading surface stays open. Checkout is an explicit selection. A provider return can trigger order confirmation, and only a verified receipt can grant points. The reader chooses whether to send the original question again. The billing URL carries the interface language and leaves source text, reading position and draft on the reading surface.

### Where to accept payments

| Channel | Delivery decision |
| --- | --- |
| Web | Use the existing Creem checkout. Verify the sandbox checkout, completion, delivery, renewal, cancellation and refund as separate steps. Launch monthly first once the actual product is cleared for live sales and the intended rollout scope is ready. |
| Downloadable macOS app | Read the same account balance and use the official Web billing page for purchases. Use an explicit user action to open the browser and refresh on return. Keep the local library and system reading usable regardless of account state. Verify this flow in a downloadable build before promising it. |
| iOS and Mac App Store builds | Design around Apple StoreKit and the relevant storefront rules. Validate signed transactions server-side and ingest App Store Server Notifications V2. Restore purchases and associate them with the correct Leafhour account via an app account token. Keep store transactions and refunds scoped to the provider and environment. Prevent duplicate memberships across providers before making the offer available in both. Review whether the actual product qualifies for any reader entitlement, including its AI features. |
| Self-hosted | Keep the local reading and migration path independent of the payment account. Operators configure and pay their own model providers if they enable generation. |
| Other platforms | Web covers Windows, Linux and Android at the pilot stage. Consider a native Android app or Google Play billing only after sustained demand and a separate review of its purchase rules. |

See [Apple payment rules](https://developer.apple.com/app-store/review/guidelines/#payments) and [App Store Server Notifications V2](https://developer.apple.com/documentation/appstoreservernotifications/app-store-server-notifications-v2).

### Payment providers to assess

| Provider | When it fits |
| --- | --- |
| Creem | First choice while the existing integration supports the model. Confirm the classification of question answering, translation, the automatic book-scoped prompts and the prepaid allowance. Check the actual product approval and any required credit or moderation integration before live activation. [Account review](https://docs.creem.io/merchant-of-record/account-reviews/account-reviews) |
| Paddle | First alternative to contact for a merchant-of-record service that handles subscription billing and indirect tax. Ask whether the actual product and legal seller are eligible and how recurring AI allowances are treated. Review the fixed fee at a US$5 price. [Pricing](https://www.paddle.com/pricing) · [Acceptable use](https://www.paddle.com/help/start/intro-to-paddle/what-am-i-not-allowed-to-sell-on-paddle) |
| Stripe Managed Payments | Alternative merchant-of-record path if the seller and product qualify. Compare the added Managed Payments fee with processing and billing costs. Ordinary Stripe Payments is also an option if the operator is set up to handle the tax and merchant obligations. [Managed Payments](https://docs.stripe.com/payments/managed-payments) · [Pricing](https://stripe.com/pricing) |
| Lemon Squeezy | Their official notice says new sign-ups are closed and service shuts down on March 31, 2027. [Service notice](https://docs.lemonsqueezy.com/) |

Suggested question for provider review.

> Leafhour is an open-source ebook reader with an optional hosted subscription. Readers upload books they are entitled to use. They can request paragraph translations and ask questions tied to passages, with cited answers. The reader also has optional automatic prompts based on recently visible book text. The US$5 monthly subscription includes 100 non-expiring credits for user-triggered AI tasks. Can this workflow be approved for our legal seller, where can we receive payouts, and do you require a provider-managed credit wallet, moderation integration or separate review for any part of the service?

### Release evidence and rollout

Use an isolated test-mode origin and ledger for initial acceptance. The production Linux runtime is documented in [infra/linux](../infra/linux/README.md). Its service environment owns the live billing configuration. The current usage mode is deployment-wide. Before any limited production cohort, implement and verify per-account admission across checkout, authorization and AI requests, or use a distinct pilot deployment with isolated accounts. Turning on metered mode for the public service would change AI access for its current beta users on every client.

Keep product amounts, payment environment, verified account and receipt identity bound before granting rights. Check sandbox payment and signed webhook delivery, duplicated and out-of-order events, renewal, cancellation, refunds, and the ability to keep reading and export when payment or generation fails. Release stopped or failed work without a debit. Keep existing production beta usage outside the financial ledger.

On December 3, the authenticated Creem test catalog returned matching monthly and annual products. The real sandbox checkout accepted a test card. Provider reconciliation granted 100 points to the isolated account, with a second reconciliation preserving the same balance. The subscription owner opened Creem's test customer portal, while an unrelated account received a 404. The cancellation screen reported that the subscription could no longer be canceled. The provider API confirmed its status was canceled, and the isolated balance remained 100 points.

The public catalog continued to report beta mode with checkout unavailable. Delivery of signed provider webhooks to an isolated deployment and actual provider renewals and refunds remain open. Local tests exercise those operations with fixtures, including duplicate delivery and ledger reconciliation.


## Production launch and founding-reader allowance

### What readers get

| Reading plan | Product promise |
| --- | --- |
| Free reading | Read complete eligible public editions and your own supported books, revisit saved translations or answers, make notes and export the library without using points. Offer rights-cleared, editorially verified full translations as free editions when available. Those editions use separately documented distribution rights. |
| Founding-reader pilot | Proposed one-time grant of 2,500 points per verified reader on an isolated metered pilot. Ten invited accounts would require a point budget of up to 25,000, plus any trial grants already recorded in that ledger environment. Remaining points stay available if new grants pause. |
| Hosted subscription | Keep the existing US$5 monthly SKU for the end-to-end payment verification. Before public marketing, use actual usage and provider invoices to choose a recurring allowance that makes sense after the founding grant. Version any new SKU and retain existing purchase terms and balances. |

The local library service loaded three complete English originals with the following paragraph counts after excluding source headings. The included Mandarin files are opening samples.

| Edition | Source paragraphs | Both translations already saved | Source paragraphs over 4,000 characters |
| --- | ---: | ---: | ---: |
| Alice's Adventures in Wonderland | 805 | 6 | 0 |
| Meditations | 732 | 4 | 3 |
| Walden | 566 | 4 | 8 |

At the current prices, 2,500 points can fund up to 2,500 new one-point paragraph requests, or a mix of translations and four-point cited questions. Across the three measured books, 2,078 untranslated paragraphs are within the single-paragraph character limit before further request checks. The eleven longer paragraphs require a separately verified translation path with stable source anchors. The pilot supports on-demand translation under the existing reader limits. Preparing distributable full translations needs separate rights, coverage and quality checks. Continue presenting the original text where translation is missing.

### Financial limits and rollout

The point budget limits grants in the ledger. The operator approved a US$100 pilot model budget conditional on proving the hard spending cap before activation. The configured DeepSeek balance endpoint returned account-level availability. It supplied no dedicated pilot limit. Leave the larger grant and public paid offers inactive until verification is complete. [DeepSeek balance API](https://api-docs.deepseek.com/api/get-user-balance/)

For the first funded cohort, give eligible work a dedicated runtime and provider credential. Restrict the enabled model paths to those with a known upper bound per request. Reserve that amount in a shared, durable budget before each external call, including retries, and settle from authoritative usage. Count unknown and in-flight attempts at their reserved maximum. If the budget store is unavailable or the worst-case amount does not fit, stop new inference before dispatch and leave reading and saved results available. Test parallel requests at the cap, restart recovery and missing usage against idle pilot credentials before opening the cohort. Keep storage and payment fees separate. Conversation, speech and any sponsored background jobs require their own verified handling before they can use the pilot credential. [DeepSeek prices](https://api-docs.deepseek.com/quick_start/pricing/)

Run the following phases on the approved deployment and seller account.

1. Use the approved isolated endpoint `https://billing-qa.leafhour.com/api/webhooks/creem` with a distinct test ledger. Register only test events and store the signing secret in the isolated service environment. Roll back by disabling the test endpoint in Creem and removing the isolated ingress route while retaining the acceptance records.
2. Test provider-originated signed delivery, retries, paid-cycle renewals, failures, cancellation and refunds. Compare provider receipts with ledger grants and adjustments, including a repeated or out-of-order event. Check a distinct account cannot view, cancel or reconcile the order. Existing local fixtures exercise these cases. The previous real sandbox checkout used provider reconciliation, with a single 100-point delivery and provider-confirmed cancellation.
3. Confirm the actual Leafhour reading features with Creem review. Verify the legal seller, live payout and product configuration, published checkout terms, tax and refund handling. Install the verified source on the authorised VPS release path with new checkout paused, and confirm source identity, HTTPS and preserved read/export access before any paid rollout.
4. Start the small metered pilot at the approved isolated origin, or deploy account-level admission first. The current mode applies to an entire deployment, so keep the public Beta instance outside the pilot. Approve the currency spend cap and invite count before enabling the large trial. Record live cash transactions separately from sandbox activity.
5. If new purchases must pause, set `READER_BILLING_CHECKOUT_ENABLED=false` and keep the billed account and webhook service running. Previously issued Creem checkouts may still complete. Track and settle them according to their original terms. Set the trial grant to zero to pause new gifts. Monitor existing purchased balances and usage independently.

Read-only production checks found the public catalogue still in beta with checkout disabled. Before acceptance, the Creem test account had no registered endpoints and the local sandbox had no signing secret configured. The production HTTPS route returned 405 to GET, which confirms routing only. [Creem webhooks](https://docs.creem.io/code/webhooks)

The approved sandbox hostname was unavailable during this verification. A temporary CLI-mode Creem endpoint delivered an authentic signed `refund.created` from a prior US$5 test payment. The old handler returned HTTP 409 because the event lacked complete monetary facts. The authenticated transaction API confirmed the full sandbox refund. The updated handler verifies the currency, order, transaction, environment and subscription bindings before using that transaction's refund totals. A locally signed sparse-event fixture against the real sandbox transaction moved the isolated balance from 100 to zero. A duplicate produced one refund adjustment in total. The real event was acknowledged with its original 409. The temporary endpoint was disabled and its local signing secret was removed. Production-style HTTPS delivery and successful replay of the actual refund notification still need acceptance. [Creem CLI delivery](https://docs.creem.io/code/cli#local-webhooks)
