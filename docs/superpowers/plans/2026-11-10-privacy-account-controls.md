# Privacy and account controls implementation plan

**Goal:** deliver truthful hosted policies, explicit third-party AI consent, and in-app account deletion initiation with an auditable manual fulfilment workflow.

**Architecture:** persist owner-scoped, versioned privacy choices in the existing document store. Enforce before network AI operations; native and web controls share `/api/account/privacy`. Account deletion is an idempotent authenticated request with a 30-day target and separate completion evidence, not an immediate-purge claim. Existing exports remain usable. No real account/data is deleted during verification.

**Tech Stack:** existing Node services, HTML/modules, SwiftUI; no new dependency.

**User authority:** user approved personal operation, no use of private content for Leafhour training, default no search indexing, delegated reasonable retention/shutdown choices and requested direct implementation. Product defaults and ordinary chat send-without-reconfirmation remain. Location/legal name are not invented. Main/PR/merge authorized by AGENTS.md; production must use existing publisher.

## Interfaces
- `GET /api/account/privacy`: `{revision:'2026-11-10',grants:{readingAI:false,speech:false,transcription:false},deletion:null|receipt}` plus disclosure content; POST exact revision and full boolean grants object persists current identity only.
- `POST /api/account/deletion`: `{confirm:true}` → `{requestId,status:'requested',requestedAt,completeBy}`; GET same path returns receipt/null. 30 days is operator fulfilment target, not provider backup expiry. Failed persistence is never success. Anonymous/owner mismatch denied.
- AI rejection: HTTP 428 with `{error,code:'ai_consent_required',scope,revision}`. Account deletion pending: 403 `account_deletion_pending` for new AI work. Read/export/history/cancel remain available. No migrations or new credentials.

## Tasks
1. Backend privacy gate (root): meaningful failing service/HTTP tests, owner/revision/revoke/pending-account and route classification. Persist choices, route guards, shared four-language disclosure copy. Scope all new external AI operations, retain reads/cancels and local reading. Baseline affected tests, then suite/build.
2. Deletion workflow: meaningful failing tests, persistent idempotent request/status/index and minimal operational runbook with verification/evidence-before-completion. API wired by root; no automatic live deletions. Never mark physical erase or provider token revocation complete without evidence. Include backlog inventory tooling if safe.
3. Native controls: first-use opt-in and settings revoke, three independent scopes, no automatic prompt acceptance; deletion screen confirmation/receipt/deadline/export, privacy/terms links. Local owner and account-switch safety. Native build and meaningful domain tests.
4. Policies/web controls: four locales privacy rewrite, current beta vs historical payment terms, no training by Leafhour, actual provider categories/uncertainty, sharing noindex boundary, deletion/manual timeline, shutdown 30-day notice/export and unused paid entitlement handling recommendation. Web settings controls share endpoints. Preserve existing account storage/exports.
5. Review and delivery: independent code review, fix important findings; affected tests/full suite/build and iOS build. Commit only this task; PR CI then normal merge. Track production separately, no bypass of hourly publisher. iOS binary release is separate from source delivery.

## Review focus
- Wrong owner and old revision never grant consent; disabling never grants a sibling category.
- Automatic reading guide/imported audio must not send before consent; reads/cancel/export remain possible.
- Deletion requests survive restarts and duplicate submissions, no fake completion; no test touches real user records.
- Provider/config changes must not silently expand disclosed scopes; external MCP grant is separate.
- Policy promises reflect implementation and unresolved backups/operator/vendor facts stay explicit.

## Ledger
- Baseline source: c3fb1ab0. Original checkout's untracked research/output preserved; isolated managed worktree.
- Decision: manual deletion within 30 days is appropriate during beta; completion requires operational evidence and confirmation. Provider backup retention remains unverified, never invent a number.
- Decision: minimum age 18 during beta; not child-targeted. Operator cubxxw as individual, actual legal jurisdiction remains to confirm before paid expansion.
- Decision: planned shutdown gives at least 30 days notice/export where feasible and reviews unused paid rights for proportional refund; emergencies may interrupt earlier with notice as soon as possible. This is documented policy, not a new billing automation.

## Execution record
- Backend/service and HTTP privacy tests passed; covers independent grants, revision/owner checks, CAS stale rejection, dispatch-time revalidation, pending deletion and export access.
- OCR, cover and speech explicit privacy rejection regressions were tested RED then GREEN; real uncertain paid requests remain protected.
- Deletion requests and evidence-aware operator closeout use synthetic data only.
- Four-locale policy, first-use web, settings and copy-ledger checks passed. Web fixture interactions/screenshot checks and native compilation/core tests are recorded in the verification README.
- Independent whole-branch review completed. All actionable code findings were fixed with regressions; upstream Apple revocation capability remains an explicit operational limitation rather than a shipped claim.
- Full repository verification and delivery receipts will be appended after completion.
