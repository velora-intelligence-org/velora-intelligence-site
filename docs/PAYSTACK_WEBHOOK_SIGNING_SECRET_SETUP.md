# Paystack live webhook signing-secret setup

## Purpose
Velora accepts a paid-order transition only when PostgreSQL validates the timestamped `Paystack-Signature` HMAC-SHA512 header against a live signing secret stored in Supabase Vault. The shared Edge Function `service_role` cannot read or modify Vault directly after migration `20261229120000_restrict_service_role_vault_access.sql`.

## Required provider configuration
1. In the Paystack dashboard, create or retrieve the **live webhook signing secret** (the secret value begins with `whsec_`) and copy the exact provider signing key ID (`whk_...`) associated with that secret. Do not use the Paystack API secret key.
2. Configure the webhook URL as:
   `https://gecptrxvdjwdtlktmmry.supabase.co/functions/v1/paystack-webhook`
3. Sign in to Velora using the workspace owner/admin account and open `paystack-webhook-settings.html`.
4. Enter a label such as `live-primary`, the exact `whk_...` provider key ID, and paste its matching signing secret directly into the password field. Each key ID is uniquely bound to its Vault secret; a valid HMAC paired with a different key ID is rejected. The database checks owner/admin membership and stores the secret in Vault. The secret value is not returned to the browser.
5. Send a Paystack test webhook (test mode must not mark a live order paid) and confirm the live webhook delivery uses the timestamped `Paystack-Signature` header. Configure the live signing secret before accepting live payments.
6. During key rotation, add the new key under a new label first. Keep both labels active during the provider overlap (Paystack sends two `v1` signatures), then deactivate the old label after the overlap ends.

## Security behaviour
- Only the timestamped `Paystack-Signature` header is accepted. The deprecated `X-Paystack-Signature` fallback is not trusted. Do not deploy this handler until Paystack deliveries are confirmed to include `Paystack-Signature`; keep the Paystack API secret key until that confirmation and until other API workflows no longer need it.
- PostgreSQL checks the exact raw UTF-8 body, timestamp tolerance, key ID, HMAC-SHA512 signature, live domain, transaction status, reference, amount and currency.
- The paid-order transition, verified revenue receipt and fulfilment queue row are committed in one database transaction. Signed test-mode events are acknowledged but ignored; they never change live order, revenue or fulfilment state.
- Browser return checks and owner reconciliation are read-only with respect to the paid status. They cannot promote a transaction to paid.
- Failed checkout initialization may still mark a pending order failed. Paid orders cannot be downgraded; refunds need a separate signed refund workflow.
- Verified revenue ledger entries cannot be edited or deleted; corrections require a separate reversal/adjustment entry. The migration aborts if any existing verified receipt rows or paid store orders are present, so legacy payment state must be audited before rollout.
- No production payment is initiated by the configuration page or CI tests.

## Scope

This verifier covers Paystack store-order receipts only. Receipts from any other provider must remain unverified until that provider has its own independently authenticated server-to-server proof path; do not use a manual owner action or this Paystack RPC to verify another provider's receipt.

## Rollout
Do not apply the migration or deploy Edge Functions until the dependent Vault-isolation PR and this PR receive independent security review and staging validation. After the signing secret is stored in Vault and the database-backed webhook has been staged, remove obsolete project-wide Edge Function variables `PAYSTACK_LIVE_WEBHOOK_SECRET` and `PAYSTACK_WEBHOOK_SECRET`. Do not remove the Paystack API secret key while other verified API workflows still require it.
