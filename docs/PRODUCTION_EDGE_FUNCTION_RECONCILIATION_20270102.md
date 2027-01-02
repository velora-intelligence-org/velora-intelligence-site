# Production Edge Function Reconciliation — 2027-01-02

## Purpose and decision

This is a read-only reconciliation record for three security- and money-sensitive Supabase Edge Functions. It compares the deployed `index.ts` returned by the Supabase Management API with the corresponding file on GitHub `main` at the reconciliation baseline below.

**Decision: DO NOT DEPLOY from this report.** The differences are material. This document is not a deployment authorization, does not establish that the production database has the required RPCs/migrations, and does not validate secret values or external provider configuration.

## Baseline and method

- Supabase project: `gecptrxvdjwdtlktmmry` (`eu-west-1`), PostgreSQL `17.12.0.002`.
- GitHub repository: `velora-intelligence-org/velora-intelligence-site`.
- Main baseline commit: `235100ecafc69e6187ad00cc7c733373aa38d7fc`.
- Production function inventory reported the project `ACTIVE_HEALTHY`; all three functions reported `ACTIVE`. This is deployment status only, not correctness.
- Deployed source hashes below are Supabase `ezbr_sha256` values. Main values are GitHub blob SHAs, not SHA-256 source digests; they are intentionally labelled differently.
- Full deployed function source was retrieved for each function and compared to the exact main-branch entrypoint.
- Environment-variable names are inferred from source references only. Secret values were not read or recorded.
- No production write, migration, secret change, schedule change, or deployment was performed.

## Reconciliation matrix

| Function | Deployed version / source SHA-256 | Main entrypoint blob SHA | Material difference | Risk / disposition |
|---|---|---|---|---|
| `velora-sector-opportunity-source-verifier` | v22 / `da85ce30040b43bcdf8be99ece631b72f93dcee27e80081727f05149b8a50dab` | `8dba6cc6a6ff6e73f8259d5bab99604c5fc471c6` | Deployed entrypoint lacks imports for `assertScheduledSourceAllowed` and current-status evidence classification. It does not use the source-run heartbeat/finalizer RPCs or the source registry/source-run tables present in main. Main adds source-rights preflight, current-status classification, and CAS predicates across source and current-status state. | Stale writes and unsupported source checks remain possible in the deployed version. Keep current-status dependent automation fail-closed; do not replace until migration/RPC and integration gates pass. |
| `velora-referral-revenue-engine` | v2 / `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b` | `c9a5f43d0965763aef6589bf408f0fedd209dac0` | Deployed source accepts an owner-submitted payment reference plus HTTPS evidence URL and can mark a receipt verified without provider transaction verification. Main uses shared origin policy, reads verified receipts through `velora_list_verified_revenue_receipts`, and limits manual recording to forecasts/agreements/invoices through `velora_record_manual_revenue`; it rejects payment references/evidence in the manual path. | Critical revenue-integrity risk. Do not count legacy claimed receipts as collected revenue. Preserve ledger read-only until reconciliation with provider records and review of historical rows. |
| `paystack-webhook` | v18 / `99b0a24a1d26a9a4164bca5a89f64c0f1e7e88b0ea483a3387481c850642ce1f` | `da073fd072925172958043403451a4e0a04d4c8f` | Deployed source includes legacy `X-Paystack-Signature` compatibility and direct provider-verification logic. Main accepts only `Paystack-Signature`, preserves exact raw bytes, and delegates verification/payment-state transition to `velora_process_paystack_webhook`. Deployed source references Paystack secret environment variables; main entrypoint does not. | Do not switch webhook until the target RPC/migration is confirmed in production, provider signing configuration and delivery behavior are tested, and rollback/replay handling is proven. Do not rotate secrets as part of source reconciliation. |

## Dependency and configuration checks

### Verifier

Main imports:
- `npm:@supabase/server@1`
- `../_shared/source-rights-preflight.ts`
- `../_shared/sector-current-status-evidence.ts`

Main database dependencies:
- Tables: `sector_opportunities`, `sector_source_registry`, `sector_source_runs`
- RPCs: `velora_heartbeat_source_run`, `velora_finalize_source_run`

Deployed source only references `sector_opportunities` among those tables and does not call the two source-run RPCs. Production existence, grants, and behavior of the main dependencies were not proven by this source comparison.

### Referral revenue engine

Main imports:
- `https://esm.sh/@supabase/supabase-js@2.49.1`
- `../_shared/velora-cors.ts`

Main environment names referenced: `SUPABASE_URL`, `SUPABASE_ANON_KEY` / `SUPABASE_PUBLISHABLE_KEY`, `SUPABASE_SERVICE_ROLE_KEY` / `SUPABASE_SECRET_KEY`.

Main database dependencies:
- Tables: `organizations`, `global_sales_prospects`, `commercial_deals`
- RPCs: `velora_list_verified_revenue_receipts`, `velora_record_manual_revenue`

The deployed function references `global_revenue_ledger` directly. The production RPCs, grants, and data history have not been verified by this report.

### Paystack webhook

Main imports:
- `https://esm.sh/@supabase/supabase-js@2`

Main environment names referenced:
- `SUPABASE_URL`
- `SUPABASE_SERVICE_ROLE_KEY` / `SUPABASE_SECRET_KEY` / `SUPABASE_SECRET_KEYS`

Main database dependency:
- RPC: `velora_process_paystack_webhook`

Deployed source references Paystack secret environment names including `PAYSTACK_LIVE_WEBHOOK_SECRET`, `PAYSTACK_SECRET_KEY`, and `PAYSTACK_WEBHOOK_SECRET`, and directly touches order/ledger/fulfilment tables. Secret values were not inspected. The production RPC's presence, signature-key registration, exact signature algorithm, timestamp policy, replay/idempotency behavior, and order matching require separate verification.

### JWT configuration

The main `supabase/config.toml` sets `verify_jwt = false` for `paystack-webhook` and `velora-referral-revenue-engine`. The production inventory also reported `verify_jwt=false` for these functions and the verifier. This is not sufficient proof of endpoint security: handlers must enforce their own authentication and provider/scheduler authentication correctly. No JWT setting was changed.

## Required release gates

1. **Independent security review:** request the `velora-security-reviewers` team to review this report and the exact current main entrypoints plus shared dependencies and migrations.
2. **Migration/RPC proof:** use bounded, read-only production queries to confirm required RPC signatures, ownership, grants, triggers, and migration ledger state. A failed or timed-out query is not evidence of absence.
3. **Verifier tests:** isolated integration tests must execute the actual Edge Function handler and demonstrate source-rights denial, current-status classification, concurrent stale-write rejection, source-run lease loss, and finalizer failure behavior.
4. **Referral reconciliation:** identify and quarantine legacy unverified-by-provider receipt rows; reconcile each candidate against Paystack/provider records and order IDs. Do not rewrite historical rows until reviewed and backed up.
5. **Webhook tests:** prove valid, invalid, stale, duplicate, mismatched-order, missing-signature, and key-rotation overlap behavior against isolated test credentials and a non-production database. Confirm the exact raw-body signing algorithm with current Paystack documentation/configuration.
6. **Rollback plan:** preserve deployed source snapshots and current function versions; record the exact prior function source, JWT setting, env-name inventory, migration state, webhook delivery behavior, and rollback command/owner. Define replay/reconciliation after rollback.
7. **Preview and staging:** run the exact main commit in isolated/staging infrastructure first. Confirm all required migrations and RPCs are present before deploying functions.
8. **Explicit production authorization:** no production deployment, migration, secret rotation, schedule activation, or payment processing change based solely on this report.

## Rollback and incident considerations

- A code rollback alone may not reverse database writes or provider events. Payment state and webhook events need idempotent replay/reconciliation.
- Do not roll back a migration automatically if it may have been used by later code or contains production data.
- Keep the current payment path and revenue ledger under observation; never infer cash receipt from a referral claim or pipeline row.
- Preserve function source snapshots and audit metadata before any future deployment.
- Any suspected false-positive verified receipt should be excluded from revenue reporting pending independent reconciliation; preserve the original row and audit trail.

## Out of scope / not claimed

This report does not prove the entire Supabase project is secure, that all 72 functions are aligned, that any payment was received, that opportunities are currently open, that submissions succeeded, or that the website is deployed from this main commit. It is limited to the three named functions and source-level dependencies listed above.


## Production RPC catalog follow-up — 2027-01-02

The project was rechecked and reported `ACTIVE_HEALTHY`. A bounded, read-only `pg_proc` catalog query scoped to schema `public` and the five exact RPC names listed below returned **zero rows**:

- `velora_heartbeat_source_run`
- `velora_finalize_source_run`
- `velora_list_verified_revenue_receipts`
- `velora_record_manual_revenue`
- `velora_process_paystack_webhook`

A separate single-name lookup for `velora_finalize_source_run` also returned zero rows. This is a successful catalog query with an empty result, not a connection timeout. Therefore these exact public RPC names are absent from the current production catalog snapshot. This does not rule out differently named legacy functions or RPCs in another schema, and does not by itself prove the migration ledger is complete or incomplete.

**Release consequence:** the main entrypoints that depend on these RPCs cannot safely replace the deployed versions yet. First reconstruct and review the required migrations, verify all dependencies and grants in an isolated PostgreSQL 17/Supabase-equivalent environment, then obtain independent security review and explicit production authorization. No production mutation was performed for this check.


## Deployed function inventory refresh — 2027-01-02 (read-only)

A fresh Supabase Management API inventory on project `gecptrxvdjwdtlktmmry` returned **72 deployed Edge Functions**, all reporting `ACTIVE`. This is an inventory snapshot only; ACTIVE does not establish source parity, correct configuration, or safe behavior. The comparison baseline is GitHub `main` at `089b4ab53e05fa8926bcfa3cc7bcfa470a7fab2f`.

The following security- and revenue-sensitive versions were present in that inventory:

| Function | Deployed version | Current disposition |
|---|---:|---|
| `velora-sector-opportunity-source-verifier` | 22 | Known stale relative to main's source-rights/current-status and source-run lifecycle changes. Do not use it to promote generic records to verified-open. |
| `velora-grantsgov-detail-enrichment` | 14 | Older than current main transport/CAS hardening. Keep production execution unchanged pending reviewed baseline and independent transport review. |
| `velora-application-preparer` | 16 | Deployed, but preparation remains disabled; do not infer readiness from function presence. |
| `velora-scheduled-application-preparer` | 16 | Deployed scheduled entrypoint; no activation or schedule mutation authorized. |
| `velora-referral-revenue-engine` | 2 | Known legacy receipt-trust risk: caller-supplied evidence must not be counted as verified Paystack revenue. |
| `paystack-webhook` | 18 | Known legacy signature/verification implementation; main's newer RPC-backed handler cannot replace it until migration and provider configuration gates pass. |
| `velora-grantsgov-status-reconciler` | 6 | Deployed recovered implementation; not evidence that the current-main source-specific current-status worker is deployed. |

The inventory did **not** contain `velora-grantsgov-current-status-worker`. Its absence means the current-main source-specific Grants.gov current-status verifier is not deployed under that function slug. The inventory also includes multiple legacy/alternate slugs (including `velora-agent` and `velora-agent-`, `paystack-verify` and `paystack-verify-`); do not assume these are aliases or interchangeable without inspecting their exact deployed source, route, JWT setting, and callers.

### Migration-ledger refresh limitation

A fresh `list_migrations` request timed out before returning a result. This is **not** evidence that the ledger is empty, changed, or healthy. The last successful read-only baseline remains the previously documented 154 production ledger entries versus 62 current-main migration files, with only 8 exact version matches; see the migration-ledger reconciliation document. Re-run the complete ledger comparison when the connector can return the full result. Do not replay selected migrations or infer a safe deployment order from the partial catalog.

### Safety decision

No production function was deployed, updated, disabled, or deleted. No database migration, secret change, cron change, queue mutation, application submission, webhook replay, or external provider request was performed. Keep application execution, preparation, current-status promotion, and claimed-revenue recognition fail-closed until the migration baseline, source parity, independent security review, and exact production authorization gates are satisfied.


### Direct deployed-entrypoint comparison against current main — 2027-01-02

A second read-only pass retrieved each deployed function's `index.ts` through the Supabase Management API and the corresponding current-main entrypoint through GitHub. The exact strings were compared in-memory. All four entrypoints differ; deployed SHA-256 values are Supabase-provided deployment metadata, while the main values below are Git blob identifiers and are not directly comparable hashes.

| Function | Deployed version | Deployed source SHA-256 | Main blob | Exact source match |
|---|---:|---|---|---|
| `velora-sector-opportunity-source-verifier` | 22 | `da85ce30040b43bcdf8be99ece631b72f93dcee27e80081727f05149b8a50dab` | `713ab56ad703505ae4ceb0361d5a443b690d06c2` | No |
| `velora-referral-revenue-engine` | 2 | `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b` | `c9a5f43d0965763aef6589bf408f0fedd209dac0` | No |
| `paystack-webhook` | 18 | `99b0a24a1d26a9a4164bca5a89f64c0f1e7e88b0ea483a3387481c850642ce1f` | `da073fd072925172958043403451a4e0a04d4c8f` | No |
| `velora-grantsgov-detail-enrichment` | 14 | `9cfe6b07a7428769a77c45d1e36cbf92f03aabc0f1cf2faf21784086224cc39b` | `657ebb09bfc7f7bb1e980bc4f95b4670597e0c75` | No |

This confirms source drift for these four specific functions at the time of retrieval. It does not, by itself, prove the exact behavioral differences in every path or authorize a deployment. The earlier function-by-function review remains the basis for the identified material risks. The direct source comparison was limited to these four entrypoints; it is not a claim that all 72 functions have been individually reconciled.

The source comparison used main commit `089b4ab53e05fa8926bcfa3cc7bcfa470a7fab2f`. No deployed source was changed.
