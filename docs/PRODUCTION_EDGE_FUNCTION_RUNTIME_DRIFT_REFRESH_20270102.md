# Production Edge Function Runtime Drift Refresh — 2 January 2027

Status: read-only inventory and release-risk record. This document does not authorize function deployment, secret rotation, scheduler changes, queue activation, payments, outreach, or application submission.

## Scope and method

The Supabase project `gecptrxvdjwdtlktmmry` (eu-west-1) was queried using the Edge Function inventory and individual deployed-function source retrieval. The repository comparison used the current `main` branch at commit `31191859f040edc8b08d91a7dbd63c3337bae9d6`. This is a bounded source comparison, not a complete automated byte-for-byte manifest for all deployed functions.

The inventory returned 72 ACTIVE Edge Functions. Selected runtime versions and source observations:

| Function | Deployed version | Current-main comparison | Release disposition |
|---|---:|---|---|
| `velora-sector-opportunity-source-verifier` | 22 | Deployed source lacks current-main source-rights preflight and record-level current-status classifier imports. | Drift; do not treat generic source verification as verified-open. |
| `velora-referral-revenue-engine` | 2 | Deployed source accepts legacy reference/evidence-based receipt flow; current-main source uses constrained CORS and safer owner/revenue handling. | High risk; do not treat its receipt writes as verified revenue. |
| `paystack-webhook` | 18 | Deployed source is older than current-main timestamped signature and database RPC flow. | High risk; do not infer current webhook protections are live. |
| `velora-grantsgov-detail-enrichment` | 14 | Deployed source uses ordinary request path; current-main imports the pinned HTTPS POST transport and source-rights preflight. | Transport/source-rights drift; no deployment performed. |
| `velora-grantsgov-current-status-worker` | Not present | Current-main source exists. | Not deployed; no verified-open worker can be assumed operational. |
| `velora-application-preparer` | 16 | Deployed version is not proven to match current-main. | Preparation remains disabled pending release gates. |
| `velora-browser-agent-queue` | 10 | Deployed source requires append-only provider-attestation revalidation and keeps automatic submission disabled. | Fail-closed behavior observed in repository source; verify exact deployed source before relying on any claim beyond inventory metadata. |
| `velora-scheduled-application-preparer` | 16 | Deployed version is not proven to match current-main. | Do not activate or requeue deferred applications. |

The five key deployed sources were retrieved successfully except `velora-grantsgov-current-status-worker`, which returned Function not found. This corroborates that the current-status worker is absent from the deployed inventory.

## Safety implications

1. Do not count referral evidence URLs, manual references, opportunity pipeline records, or unverified receipts as paid revenue.
2. Do not claim current Paystack webhook protections are active until the reviewed current-main source is deployed and tested against the live webhook route.
3. Do not mark opportunities open based on the deployed generic verifier. Current-main's record-level source adapter is not deployed merely because it exists in Git.
4. Do not activate application preparation or browser submission queues while the required provider-attestation issuer is absent and current source/production migrations remain unreconciled.
5. Grants.gov detail enrichment must not be treated as using the reviewed pinned POST transport until the deployed function is reconciled.

## Required reconciliation sequence

- Obtain an independently reviewed, same-snapshot production schema-only dump and complete migration ledger provenance.
- Rehearse the exact ordered migration set on disposable PostgreSQL 17.12, including roles, extensions, grants, RLS, policies, triggers, indexes, and constraints.
- Reconcile each deployed function against an exact reviewed source commit and immutable artifact digest.
- Apply only reviewed, dependency-ordered schema changes after rehearsal and independent approval.
- Deploy functions in a staged sequence with smoke tests and rollback artifacts; do not change secrets or scheduler state as part of an unreviewed batch.
- Recheck source registry rights and official provider terms before enabling any source-specific worker.
- Keep application preparation and automatic submission fail-closed until the attestation issuer and provider-specific permission evidence are independently verified.

## Explicit non-actions

No production database writes, migrations, Edge Function deployments, secret changes, scheduler changes, queue activations, provider submissions, customer outreach, or revenue writes were performed during this inventory.
