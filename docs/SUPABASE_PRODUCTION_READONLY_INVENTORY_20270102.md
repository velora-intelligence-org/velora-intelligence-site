# Supabase production read-only inventory — 2 January 2027

## Scope and confidence

Project `gecptrxvdjwdtlktmmry` (`velora-intelligence`), region `eu-west-1`, reported `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.002`.

This is a **partial read-only inventory**, not a release audit. The table inventory and Edge Function listing were retrieved successfully. The migration listing timed out twice, and direct SQL reads also timed out. Supabase security and performance advisor checks were unavailable; health check coverage completed. An unavailable advisor is not a clean result.

No migration, SQL write, Edge Function deployment, secret operation, schedule change, or user-data mutation was performed.

## Table inventory returned by Supabase

| Table | Returned row count |
|---|---:|
| `sector_opportunities` | 70,294 |
| `sector_source_registry` | 91 |
| `sector_source_runs` | 9,705 |
| `job_applications` | 3,272 |
| `application_preparation_jobs` | 2,359 |
| `velora_portal_submission_attempts` | 1 |
| `velora_submission_authorizations` | 0 |
| `global_revenue_ledger` | 0 |
| `global_revenue_pipeline` | 57,348 |
| `commercial_contracts` | 0 |
| `commercial_proposals` | 0 |
| `store_orders` | 10 |
| `global_discovery_run_history` | 9,575 |
| `automation_jobs` | 6,327 |
| `automation_job_events` | 8,570 |
| `automation_job_artifacts` | 3,298 |
| `sector_country_coverage` | 4,233 |
| `velora_country_catalog` | 249 |
| `global_funding_opportunities` | 0 |
| `global_funding_applications` | 0 |

These are counts returned by the table-inventory endpoint. They do not establish that records are current, eligible, source-verified, submitted, paid, or otherwise operational. In particular, the 57,348-row revenue pipeline is not collected revenue; the revenue ledger currently returns zero rows. The 1 submission-attempt row is not proof of a successful submission, and the authorization table returns zero rows.

## Edge Function inventory

The project returned **72 Edge Functions, all reporting deployment status ACTIVE**. ACTIVE describes deployment state, not health, safety, or correctness.

Selected release-sensitive deployed versions:

| Function | Version | JWT verification |
|---|---:|---|
| `velora-agent` | 17 | enabled |
| `velora-browser-agent-queue` | 10 | enabled |
| `velora-application-preparer` | 16 | enabled |
| `velora-scheduled-application-preparer` | 16 | disabled |
| `velora-sector-opportunity-source-verifier` | 22 | disabled |
| `velora-opportunity-source-verifier` | 14 | enabled |
| `velora-ted-procurement-import` | 10 | enabled |
| `velora-worldbank-procurement-import` | 10 | enabled |
| `paystack-webhook` | 18 | disabled |
| `velora-referral-revenue-engine` | 2 | disabled |

These versions align with the older deployed-function drift already documented in the release-readiness report. In particular, do not treat ACTIVE as a reason to enable application preparation, auto-submission, email, or payment processing. The deployed Paystack and referral paths still require reconciliation against the safer repository implementations before production release.

## Unavailable checks and follow-up

- `list_migrations` failed with a database connection timeout. The current production migration ledger and schema parity therefore remain unverified.
- A direct read-only aggregate SQL query also timed out. Do not infer current verification-state, communication-policy, or cron values from this failure.
- Supabase security and performance advisor data sources were unavailable. Security and performance status remain **NOT VERIFIED**, not passed.
- The returned health check category was complete, but this does not replace security/performance review or end-to-end tests.

## Release decision

**NOT PRODUCTION READY.** This inventory adds current table/function metadata but does not close the existing production drift, provider authorization, verified submission adapter, receipt integrity, backup/restore, rollback, staging, or end-to-end acceptance gates. Keep production migrations, function deployments, schedule activation, external communications, submissions, payment operations, and secrets gated by independent review and explicit authorization.
