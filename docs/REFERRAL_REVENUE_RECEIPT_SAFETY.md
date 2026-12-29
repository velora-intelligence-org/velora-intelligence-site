# Referral revenue endpoint source and receipt-safety reconciliation

Captured from Supabase project `gecptrxvdjwdtlktmmry` on 28 Dec 2026.

- Deployed function: `velora-referral-revenue-engine`
- Deployed version: 2
- Deployed Edge Function bundle SHA-256: `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b`
- Deployed `verify_jwt`: false
- Handler controls: checks the request origin, validates the bearer token with `auth.getUser(token)`, and restricts the endpoint to the configured Velora owner/workspace.

## Critical finding and source-only mitigation

The deployed `record_revenue` action previously accepted `type="receipt"` and inserted a `global_revenue_ledger` row with `status="verified"`, `verified_at=now()`, and `verified_by=actor.id` based only on caller-provided amount, currency, payment reference and HTTPS evidence URL. It did not independently verify a Paystack transaction. This could create false collected-revenue figures.

This PR restores the deployed endpoint source but makes receipt creation fail closed with HTTP 409 until a trusted Paystack verification record exists. It removes the receipt type from the allowed insert types and removes caller-controlled verified receipt fields from the insert path. Forecast, agreement and invoice records remain supported with non-collected statuses.

## Validation and boundaries

- Adds a static source-contract test for owner authentication, origin validation, early receipt rejection and absence of caller-controlled verified receipt fields.
- Adds Deno type-checking to CI.
- No production deployment, database migration, ledger write, order mutation, secret change or payment request was performed.
- This is not a complete payment trust-boundary repair: the broader `store_orders` paid-state and `global_revenue_ledger` verifier authority issue remains tracked separately in PR #153 and requires a database-enforced trusted Paystack verifier design, independent review and staging.
