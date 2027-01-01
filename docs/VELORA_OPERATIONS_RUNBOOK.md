# Velora Operations Runbook

## Startup

1. Checkout canonical `main`.
2. Run `node tools/validate-site.mjs`.
3. Run `node --test tools/test-*.mjs`.
4. Run PostgreSQL 17 test steps in `.github/workflows/site-validation.yml`.
5. Review exact-head Actions results before release.

## Monitoring

- Monitor website HTTP status and exact deployed commit separately.
- Monitor Edge Function 4xx/5xx rates and log finalization errors.
- Monitor cron startup and statement timeouts.
- Monitor queue depth, lease age, heartbeat age, retry count, and dead-letter/review state.
- Monitor source freshness, verification timestamps, rights status, and importer failure counts.
- Monitor verified Paystack receipts, never pending orders or initiated transactions.

## Incident recovery

1. Stop activation by pausing the affected scheduler or communication policy.
2. Preserve queue and audit evidence.
3. Identify the exact deployed function and database migration versions.
4. Restore from a known backup only through an approved recovery procedure.
5. Reconcile idempotency keys and provider receipts before retry.
6. Record the incident in the completion and security registers.

## Restricted operations

Do not enable live email, application submission, payments, schedulers, migrations, or deployments
without written authorization and staged verification. Do not expose secret values in logs or reports.
