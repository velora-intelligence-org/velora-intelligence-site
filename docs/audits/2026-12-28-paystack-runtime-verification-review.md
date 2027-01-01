# Paystack payment-verification runtime cross-check

**Audit date:** 2026-12-28  
**Scope:** Active production `paystack-verify` v22 and `paystack-webhook` v18 source review. Read-only inspection only.  
**Disposition:** Application-layer checks are meaningful; database verifier identity remains a release blocker.

## `paystack-verify` v22

- Requires POST, allowed origin and Bearer session; calls `auth.getUser()`.
- Validates the expected Velora reference format.
- Looks up the order by both `paystack_reference` and authenticated `user.id`.
- Calls Paystack's server-to-server transaction verification endpoint.
- Requires successful response, transaction `status === "success"`, `domain === "live"`, exact transaction/order reference, safe integer amount in minor units equal to `amount_kobo`, and exact currency.
- Only after these checks does it mark the order paid and idempotently upsert the revenue receipt. It also queues fulfilment after verified payment.
- Browser redirects are explicitly not accepted as payment proof.

## `paystack-webhook` v18

- Requires POST and validates an HMAC signature over the raw request body.
- The timestamped `paystack-signature` format requires a 10-digit timestamp within 300 seconds and a matching HMAC-SHA512 signature.
- A legacy `x-paystack-signature` raw-body HMAC fallback remains. It does not itself enforce timestamp freshness.
- Validates event type and Velora reference format, finds the matching order, and independently calls Paystack's server-to-server transaction verification endpoint.
- Requires successful verification, `domain === "live"`, exact reference, amount and currency before marking the order paid.
- Fulfilment and revenue writes use idempotent upserts keyed by order.

The legacy signature fallback deserves retirement after compatibility is confirmed, or a durable event/replay ledger. Repeated deliveries still pass through fresh Paystack verification and the downstream writes are intended to be idempotent, so this is not evidence of a successful replay or duplicate revenue.

## Database trust boundary still unresolved

Both endpoints use the shared project-wide Supabase service-role credential for privileged writes. The database cannot distinguish a call made by `paystack-verify` or `paystack-webhook` from a different service-role holder. Consequently, sound endpoint logic alone does not prove that every privileged paid-order transition or verified-receipt write passed through that logic.

The database must require a verifier-only assertion that cannot be manufactured by a generic service-role caller. Use a narrowly scoped, isolated verifier identity or a cryptographically verifiable signed assertion with protected key custody and replay protection. The proof must bind order ID, user, reference, amount, currency, live provider transaction ID and event/verification time, and it must protect both the paid-order transition and receipt creation. Caller-set GUCs, JSON markers and the shared service-role key are not proof of verifier identity.

## Required tests

- Authenticated user cannot verify another user's order by guessing a reference.
- Pending/failed/abandoned/non-live transactions, reference mismatch, amount mismatch, currency mismatch and unsafe integer values never create a paid order or verified receipt.
- Duplicate and concurrent webhook deliveries create one paid transition, one fulfilment record and one revenue receipt.
- Legacy signature replay is rejected or harmless under durable event idempotency and fresh provider verification.
- Generic service-role writes cannot mark an order paid or create a verified receipt without the verifier-only assertion.
- Assertion cannot be replayed across orders, users, amounts, currencies, references, or provider transaction IDs.
- Key rotation, issuer revocation, rollback and uncertain provider responses are covered.

## Change boundary

No Edge Function was invoked. No Paystack API request, transaction, order, customer record, credential, secret or private payment data was accessed. No production row, migration, privilege, function, schedule or setting was changed. The findings were posted to PR #153 for the payment database-authority work.
