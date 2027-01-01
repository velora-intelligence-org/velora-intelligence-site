# Paystack receipt reconciliation gap — 2027-01-01

## Decision

**Payment receipt reconciliation is not release-ready.** This is a read-only source and production-permission finding. No payment was initiated, no production data was changed, and no migration or Edge Function was deployed.

## Evidence collected

### 1. Current production database permissions

A read-only query against Supabase project `gecptrxvdjwdtlktmmry` reported the following ACL for `public.global_revenue_ledger`:

- `service_role`: no table-level SELECT, INSERT, or UPDATE.
- `authenticated`: table-level SELECT, INSERT, and UPDATE are present in the ACL snapshot.
- A separate column-privilege query found only `REFERENCES` privileges for `service_role` on ledger columns; no column-level INSERT, UPDATE, or SELECT grants were present.
- `velora_manual_revenue_executor`: role does not exist in production.
- Migrations `20261229210000` and `20261229220000` are not recorded in the live migration ledger.

This is consistent with the existing service-role write boundary, but it means a deployed Edge Function cannot assume it can upsert this ledger using the service-role PostgREST client.

### 2. Deployed Paystack writers still use direct ledger upserts

Read-only retrieval of the deployed functions showed:

- `paystack-webhook` is ACTIVE, version 18.
- `paystack-verify` is ACTIVE, version 22.
- Both call `admin.from("global_revenue_ledger").upsert(...)` using the shared Supabase service-role client after a successful live Paystack transaction verification.

The deployed writer path therefore does not match the current ledger ACL. No live payment was used to provoke or confirm a runtime failure; this is a static permission incompatibility, not a claim about a specific transaction.

### 3. The merged receipt-read migration expects a different evidence contract

The repository's `20261229220000_verified_receipt_read_completeness.sql` only exposes receipt rows when `evidence_notes` contains all of:

- `verification = "paystack_webhook_signature"`
- `payload_sha256`
- `signature_timestamp`
- `paid_at`

The currently deployed `paystack-webhook` and `paystack-verify` writers instead emit:

- `verification = "server_to_server_success"`
- `transaction_id`, `channel`, and `paid_at`
- no `payload_sha256` or `signature_timestamp`

Consequently, even if the write-permission mismatch were solved independently, the current receipt-read predicate would exclude receipts written by these deployed functions. The read migration is also not applied in production.


### 4. The existing ledger trigger independently rejects the deployed service-role writer

A fresh read-only inspection of production found the following trigger on `public.global_revenue_ledger`:

- `guard_global_revenue_verification()` runs before INSERT and UPDATE.
- When a new row has `status = 'verified'`, the trigger calls `private.is_org_member(organization_id, ARRAY['owner','admin'])` and raises an exception unless that check succeeds.
- The production definition of `private.is_org_member(uuid,text[])` checks membership using `organization_members.user_id = auth.uid()`. It is a SECURITY DEFINER function, but the membership test still depends on the caller's user JWT identity.
- The deployed Paystack writers use a service-role Supabase client rather than an owner/admin user JWT. A service-role request has no workspace member identity for `auth.uid()`, so the verified-row trigger guard is an additional independent incompatibility with the current direct-upsert path.

This finding is based on the live trigger/function definitions and the deployed caller construction. No write was attempted. Do not weaken or remove the trigger, add service-role membership exceptions, or grant broader privileges as a workaround. The provider writer boundary must be deliberately designed and tested so only the isolated verifier can make the narrowly validated transition while normal owner/admin verification remains intact.

## Required remediation before any production migration or deployment

1. Define one canonical, versioned Paystack verification evidence contract shared by webhook and user-initiated verification. Distinguish webhook-signature validation from server-to-server transaction verification; do not label one as the other.
2. Replace direct ledger upserts with a narrowly scoped receipt-write boundary. It must bind the exact paid order, provider reference, transaction ID, amount, currency, live domain, and persisted paid timestamp, and be idempotent on the store order.
3. Do not grant the shared `service_role` general INSERT/UPDATE on `global_revenue_ledger` to make the existing upserts work. The writer boundary must be inaccessible to unrelated shared-service-role callers, with its principal/credential isolation independently reviewed.
4. Make the receipt-read RPC validate the persisted verified transaction/order relationship and exact paid timestamp. JSON metadata shape alone is not proof of provider settlement.
5. Add PostgreSQL 17 tests for authorized provider writes, rejection of forged/shared-service-role writes, mismatched order/reference/amount/currency, duplicate events, timestamp mismatch, webhook retry, verify/webhook race, and owner-scoped receipt reads.
6. Run exact-head CI, obtain independent security review of the role/ACL and all SECURITY DEFINER paths, then obtain explicit production authorization. Do not apply either merged receipt migration until these gates pass.

## Scope and safety

This document records source and live ACL evidence only. It does not change Supabase, payment secrets, deployed Edge Functions, store orders, revenue rows, webhooks, or customer communications. It does not claim that any customer payment failed or that revenue was lost.


## Source-controlled main reconciliation — 1 January 2027 (refreshed after PR #288)

The production observations above describe the last read-only live audit and must not be confused with current GitHub source. PRs #286 and #287 updated the receipt writer and its PG17 tests; PR #288 has now merged as `7c1d6582bbe675f9dadec41eea4c2bb9a62d5df7`. A further read-only Supabase MCP recheck was attempted on 1 January 2027 but timed out twice; no new production state is inferred from those failed reads.

### Current main payment write path

- `paystack-webhook` validates the modern timestamped `Paystack-Signature` against the exact raw request bytes and timestamp window. It reads the matching order and verifies the transaction server-to-server against the live Paystack API, including reference, stored amount, currency, transaction ID, and provider `paid_at`.
- The webhook still performs separate privileged operations: it changes `store_orders` to paid, upserts `store_order_fulfilments`, and calls `velora_record_verified_paystack_receipt`. These operations are not one atomic transaction.
- `paystack-verify` is now read-only in main following PR #288. It reports exact server-to-server provider verification, but does not mutate the order, create a receipt, or create fulfilment. A provider-confirmed but still-pending order returns HTTP 202 with reconciliation pending signed webhook processing.
- Migration `20270101023500_paystack_verified_receipt_writer.sql` (PR #286, merged to main; not confirmed deployed) creates a NOLOGIN `velora_paystack_receipt_writer` SECURITY DEFINER owner for the receipt RPC, revokes direct ledger DML from shared roles, and grants `EXECUTE` on the RPC to shared `service_role`.

### Remaining source-level trust-boundary defect

The isolated function owner protects the ledger trigger from arbitrary direct DML, but the RPC is still callable by any holder of the shared `service_role` credential. The caller supplies `p_verification`, `p_paid_at`, transaction ID, amount, currency, evidence URL, payload hash, and signature timestamp. The database function checks consistency against an already-paid order and metadata shape; it does not itself validate the raw webhook body, HMAC, timestamp window, or Paystack transaction API response. The shared service-role caller also retains the order update path needed to satisfy the current paid-order precondition. Therefore the `current_user` trigger check only identifies the SECURITY DEFINER owner; it does not authenticate the original RPC caller as Paystack.

PR #288 materially reduces risk by removing writes from the customer-facing verification endpoint, but it does not repair the webhook or receipt-writer trust boundary. PR #220 remains draft and is 449 commits behind current main; its old approvals are not approval of a current-main reconstruction. Its SQL also needs corrections before reuse: reject missing/invalid provider `paid_at` rather than substituting `now()`, bind currency to the exact stored order rather than hard-code NGN, and reconcile metadata with current checkout fields.

### Required final architecture

1. The database-owned verifier receives exact raw request bytes and the modern `Paystack-Signature` header, resolves an owner-registered Vault secret by `whk_` key ID, validates timestamp and HMAC-SHA512 inside the database boundary, and does not accept caller-supplied booleans or verification labels as proof.
2. It validates the event and exact order identity against current checkout state: order ID, Paystack reference, product ID/slug metadata, customer email, integer minor-unit amount, stored currency, live domain, successful status, positive transaction ID, and a valid provider `paid_at`. Missing or invalid `paid_at` is rejected; no synthetic timestamp is allowed.
3. In one transaction, it records a replay/idempotency key, transitions the exact eligible order, inserts exactly one verified receipt, and creates the fulfilment queue row. Duplicate or concurrent delivery must return a stable idempotent result without creating a second receipt or fulfilment.
4. Shared `service_role` cannot assume the verifier role, read the signing secret, invoke an internal core with fabricated arguments, or write verified receipts. Public RPC entrypoints accept raw provider evidence only and have explicit narrow grants.
5. The customer verification endpoint remains read-only until it can rely on the same database-owned verifier contract. A browser callback or server-to-server response alone may not bypass the signed-event reconciliation boundary.

### Current verification and release state

- PR #288 merged to main as `7c1d6582bbe675f9dadec41eea4c2bb9a62d5df7`; its exact-head source-validation and permission-boundary workflows passed. This confirms repository CI only, not production Edge Function deployment.
- PR #220 is draft, stale, and has the independent security review request renewed. Its existing CI success is not evidence that a current-main reconstruction is safe.
- No production migration, Vault registration, Edge Function deployment, payment, or live configuration change was made in this continuation.
- The production Vercel daily deployment quota remains a separate blocker; no paid upgrade or workaround is authorized.


## 1 January 2027 follow-up — consolidated remediation

Current-main remediation is in [PR #293](https://github.com/velora-intelligence-org/velora-intelligence-site/pull/293). Its exact-head GitHub checks passed, including:
- PostgreSQL 17 and actual Supabase Vault migration/runtime tests;
- private verifier role isolation and revocation of the old shared-service-role receipt writer;
- signed callback exercised through isolated PostgREST;
- Paystack source contracts, exact-origin CORS, digital-delivery receipt checks and origin-bound Google OAuth return-target tests;
- public-schema permission boundary and action approval/audit tests.

The PR is ready for independent `velora-security-reviewers` review, but it is not merged. No production migration, Vault secret registration or Edge Function deployment has occurred. Production schema parity remains unverified because the read-only Supabase connector timed out during the last checks. The migration is deliberately fail-closed if legacy paid orders or verified receipts are present.

The owner-facing manual revenue action's receipt anti-fabrication regression is included in PR #293's source-contract suite. Its separate test-only PR #292 was closed as superseded to avoid duplicate edits.

## Related current-status release gate

[PR #295](https://github.com/velora-intelligence-org/velora-intelligence-site/pull/295) separately adds conservative publisher-page current-status evidence. It requires exact title identity, an explicit open signal, and a future deadline or recent publication date; it preserves Grants.gov/CanadaBuys source-specific decisions. Its Deno/source-contract tests passed, and its bounded official Grants.gov staging workflow passed against an archived-only fixture. This does not validate posted, forecasted or closed staging states and is not a production deployment.

## Frontend deployment status

The current `main` static site was published successfully to [GitHub Pages](https://velora-intelligence-org.github.io/velora-intelligence-site/). The canonical Vercel production project remains on an older revision. Vercel rejected a new production deployment with the account-wide `api-deployments-free-per-day` limit (more than 100 deployments; retry after 24 hours). No paid upgrade or quota bypass was attempted. The GitHub Pages frontend still requires the PR #293 backend-origin changes to be merged and deployed to Supabase before all browser-to-backend workflows are confirmed.
