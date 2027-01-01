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
