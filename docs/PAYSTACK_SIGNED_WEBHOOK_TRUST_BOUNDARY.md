# Paystack signed-webhook trust boundary

**Status:** Proposed in draft PR #220. Not applied to staging or production.

## Authority model

Only the PostgreSQL `velora_paystack_verifier` NOLOGIN role may transition a store order from pending to paid or create a verified provider receipt. The role is not a member of `service_role`, and the shared Edge credential cannot assume it or execute its private core function. Shared API roles also lose `TRUNCATE` and `TRIGGER` privileges on payment orders, revenue receipts and fulfilment rows because `TRUNCATE` bypasses row-level guards.

The public webhook RPC is a narrowly scoped SECURITY DEFINER wrapper granted only to `service_role`. It preserves the incoming JWT claim check, then invokes the private core as the dedicated verifier. The core validates the provider HMAC against the exact raw request bytes before touching order or revenue state. The order update, receipt insert, fulfilment queue insert, and idempotency record run in one database transaction. Verified receipts and paid-order payment identity are immutable; verified revenue entries cannot be deleted and must be corrected through reversal/adjustment records.

## Paystack signature formats

- Modern `Paystack-Signature`: timestamped HMAC-SHA512 over `timestamp + "." + raw_body`, keyed by the live `whsec_` signing secret; the timestamp is limited to a five-minute window and all supplied `v1` signatures are checked.
- Deprecated `X-Paystack-Signature` is deliberately not accepted for paid-state transitions. It is keyed by the shared live API secret, which is available to other Edge Functions and therefore cannot authenticate a privileged database transition in this architecture. If Paystack does not send the modern header, leave the order pending and configure/verify a separate webhook signing secret first. Paystack's current documentation says to keep the API secret key until the modern header is present; do not delete or rotate away the existing key until genuine deliveries carry `Paystack-Signature` and the new verifier has been staged and validated.
- Test-mode secrets are not accepted for live receipts. The database checks the signed event's live domain, success status, exact order reference, order ID, product slug, customer email, amount in minor units, and currency.
- Event payload hashes and Paystack transaction IDs are unique, making webhook retries idempotent.

## Secret registration and rotation

The migration creates owner-authenticated registration and retirement RPCs. The registration RPC stores the secret in Supabase Vault and accepts only names matching `VELORA_PAYSTACK_LIVE_WEBHOOK_SECRET` or that prefix followed by an uppercase suffix (for example, `_2027Q1`). Each secret label is bound to its Paystack `whk_` key ID; the verifier accepts a signature only when the header key ID matches that secret. The verifier sees only a filtered view of active, registered Paystack live secrets. The view is owned by Supabase's Vault-capable `supabase_admin` role; shared Edge roles lose Vault schema, table, and function privileges.

Use the owner-only `paystack-webhook-settings.html` page linked from Revenue Intelligence to add a secret label, its matching `whk_` key ID and its `whsec_` value, or to retire a secret label. Rotation requires adding the new `whsec_` secret first, confirming genuine Paystack deliveries use it, then deactivating the old label. Retired labels cannot be reused.

Do not register or copy the `sk_live_` API key into the verifier's Vault view. Do not put secret values in source code, commits, logs, screenshots, issue comments, or browser bundles. Do not register a production webhook signing secret until the migration has passed independent security review and staging validation. Confirm that genuine deliveries carry `Paystack-Signature` before enabling paid-state reconciliation.

## Other payment paths

- `paystack-verify` remains an authenticated read-only API verification endpoint. A successful API lookup is reported as provider-verified but pending signed-webhook reconciliation; it does not mark the order paid or write revenue/fulfilment rows.
- `store-admin-ops` can still mark a pending order failed when Paystack reports failed/abandoned. For a successful API lookup, it reports that the signed webhook is still required; it does not mark the order paid or queue fulfilment.
- `paystack-initialize` may still move a pending order to failed when checkout initialization fails. A later cryptographically valid `charge.success` event may recover a failed order only after the same exact order/reference/user/product/amount/currency checks; the paid-state trigger preserves this narrow path.
- Delivery-state changes remain separate from payment verification and require an already-paid order.

## Referral revenue endpoint

The owner-authenticated `velora-referral-revenue-engine` accepts only the canonical Vercel origin and verifies the workspace owner JWT against the organization owner record. Its dashboard withholds all receipt rows and reports zero verified receipts until the trusted database verifier is active. It rejects receipt creation entirely; forecast, agreement and invoice writes use the caller's authenticated JWT rather than the shared service-role credential. This endpoint does not send external contact or outreach messages.

## Required rollout gates

1. Independent review by `velora-security-reviewers`.
2. Supabase Postgres 17/Vault runtime test passes with production-equivalent roles and grants, including negative tests for generic `service_role` writes and direct core execution.
3. Confirm the production Shopify OAuth finalizer and all other Vault consumers execute through trusted SECURITY DEFINER owners before revoking shared-role Vault access.
4. Verify the exact Paystack payload fields against genuine test-mode webhook deliveries; never use synthetic data as production evidence.
5. Register the correct live secret(s) through the owner-only path only after staging approval.
6. Confirm the new webhook returns successful acknowledgements, retries remain idempotent, and order/receipt/fulfilment updates are atomic.
7. Migrate or retire all other paid-order writers, validate rollback, then seek explicit production rollout authorization.

No production migration, secret registration, payment, fulfilment, or deployment is part of this PR.
