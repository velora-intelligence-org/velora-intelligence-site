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


## Focused revenue-function evidence refresh — 2 January 2027

A second read-only retrieval was performed after the original inventory. The exact deployed metadata and source digest are:

| Field | Observed value |
|---|---|
| Function | `velora-referral-revenue-engine` |
| Deployed version | `2` |
| Runtime status | `ACTIVE` |
| Gateway `verify_jwt` | `false` |
| Deployed source SHA-256 | `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b` |
| Deployed source origin allowlist | `https://odorhenry002.github.io` |
| Current canonical site | `https://velora-intelligence-site.vercel.app` |

Important authentication distinction: gateway JWT verification is disabled, but the function itself requires a Bearer token, calls Supabase Auth `getUser(token)`, and compares the resulting actor to a hard-coded workspace owner ID. The source also checks the organization owner before processing actions. Therefore, this is not evidence of anonymous receipt-writing access. The old origin allowlist is a browser CORS restriction, not a substitute for authentication or a server-side authorization boundary.

The deployed `record_revenue` action still accepts `receipt` as an entry type, checks only that a payment reference is non-empty and the evidence URL uses HTTPS, then inserts the ledger row with `status = 'verified'`, `verified_at`, and `verified_by`. It does not call Paystack's transaction verification endpoint or a trusted Paystack receipt-writer RPC before making that classification. This is an owner-authenticated data-integrity and revenue-truthfulness risk: an owner session (or compromised owner credential) can cause an unverified reference to be represented as collected revenue. It is not proof that an outsider can do so without the owner credential.

Current-main source has the contrary guard: its manual revenue action permits only forecasts, agreements, and invoices; it rejects payment references and evidence URLs; and it routes verified receipt reads through the owner-authenticated verified-receipt RPC. Existing regression coverage is present in `tools/test-referral-revenue-engine.mjs` and `supabase/tests/paystack_verified_receipt_writer_test.sql`.

A fresh bounded production aggregate query returned:
- `global_revenue_ledger` rows where `entry_type='receipt'` and `status='verified'`: **0**
- `store_orders` rows where `status='paid'`: **0**

These counts are a point-in-time result, not a guarantee about future writes. Do not count any receipt produced by the deployed version 2 path as independently verified cash. Keep the function unreconciled and do not deploy or change its configuration until the database migration provenance, reviewed current-main source, function secret/configuration dependencies, and staged rollback plan are established.

This focused retrieval was read-only. No function configuration, production data, secrets, schedules, or payment state was changed.


## Focused Paystack webhook source reconciliation — 2 January 2027

A direct read-only retrieval of the deployed `paystack-webhook` Edge Function and the current `main` source was completed after the initial runtime inventory. This records the exact behavior observed in the retrieved source; it does not establish that a live Paystack delivery exercised either path.

| Field | Deployed runtime | Current `main` |
|---|---|---|
| Function version | `18` | Repository source; not deployed by this comparison |
| Deployed source SHA-256 | `99b0a24a1d26a9a4164bca5a89f64c0f1e7e88b0ea483a3387481c850642ce1f` | Not directly comparable to the Supabase runtime digest |
| Gateway `verify_jwt` | `false` | N/A |
| Signature header handling | Accepts timestamped `Paystack-Signature` and also falls back to legacy `X-Paystack-Signature` | Requires `Paystack-Signature`; explicitly refuses legacy fallback |
| Body handling | Reads raw bytes before verification; no explicit body-size bound in retrieved source | Preserves exact raw bytes and rejects empty bodies or bodies over 100,000 bytes |
| Verification path | HMAC verification in the function; then calls Paystack transaction verification endpoint server-to-server | Sends base64 raw body and signature to `velora_process_paystack_webhook` database RPC |
| Order / receipt writes | Direct service-role table reads, updates, fulfilment upsert and revenue-ledger upsert | RPC owns verification and database processing; function validates the RPC response |

The deployed v18 source does **not** simply accept an unsigned or unverified webhook: it verifies a signature, and for a matched order it independently calls Paystack's transaction verification endpoint and checks success, live domain, reference, amount, and currency before writing. However, the legacy `X-Paystack-Signature` fallback uses the shared Paystack API key, and the function writes directly through the service-role client rather than the current-main database verifier. The current-main implementation intentionally rejects that fallback and centralizes verification/idempotency in the database RPC.

The exact production migration state for `velora_process_paystack_webhook`, its verifier roles/permissions, and signing-key registry could not be re-established in this pass: the bounded Supabase migration/SQL requests timed out. The function's current-main source is therefore not safe to deploy merely because it exists in Git. Confirm the complete dependency migration set, live signing-secret configuration and webhook provider configuration, and staged rollback before any runtime switch. Do not remove legacy compatibility or rotate secrets without a coordinated provider configuration plan.

This source comparison was read-only. No webhook test delivery, payment request, database write, function deployment, secret read/change, or provider configuration change was performed.
