# Web billing pilot implementation plan

**Goal** Open a path from an explicit reading request to an available monthly plan while preserving source context and drafts.

**Architecture** Continue using the Creem adapter and owner-bound ledger. Share the conversation request field list between browser quoting and server validation. Represent an insufficient-balance response in the existing conversation status.

**Spec** See the December 2026 pilot and distribution notes in `docs/billing.md`.

- [x] Add red tests for a paid question tied to a selected passage, a stale beta session, and a 402 with an editable draft. Keep server authority and owner-scoped retries.
- [x] Share the field list and link the 402 status to the existing account billing page. Keep the reader open so checkout cannot consume the pending question.
- [x] Run the browser-contract tests, isolated Postgres workflows, Web build and release export check.
- [x] Exercise the real monthly checkout with a Creem test card. Confirm a verified receipt grants points once, open the owner-bound sandbox portal and confirm cancellation through the provider API.
- [ ] Deliver the provider's signed test webhooks to an isolated deployed endpoint. Verify the provider's actual renewal and refund before activating live checkout.
