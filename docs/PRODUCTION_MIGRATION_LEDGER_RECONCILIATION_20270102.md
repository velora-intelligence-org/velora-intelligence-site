# Production migration-ledger reconciliation — 2 January 2027

**Status:** read-only comparison; provenance and schema convergence are not established.  
**Project:** `gecptrxvdjwdtlktmmry` (PostgreSQL 17.12, `eu-west-1`)  
**Repository:** `velora-intelligence-org/velora-intelligence-site`, `main` at `1130ea68bb3c3446d49a65ae50c20ccc79fe790c`

## Observed counts

The live Supabase migration listing and the current `supabase/migrations` directory were compared by exact 14-digit migration version and, separately, by normalized descriptive name.

| Comparison | Count |
|---|---:|
| Live migration-ledger entries | 154 |
| SQL migration files on current `main` | 62 |
| Exact version matches | 8 |
| Live ledger versions with no exact-version file in current `main` | 146 |
| Current-main files with no exact-version ledger entry | 54 |
| Additional same-description candidates with a different version | 6 |
| Same-description candidates total (including exact-version matches) | 14 |

These are inventory counts, not evidence that the SQL in any file matches the SQL originally applied to production. The descriptive-name comparison normalizes timestamp prefixes and punctuation only; it does not compare SQL content, dependencies, or resulting schema.

## Same-description candidates requiring provenance checks

| Current repository file | Live ledger entry | Assessment |
|---|---|---|
| `20261217133000_add_structured_opportunity_evidence_states.sql` | `20261217130542` — `add_structured_opportunity_evidence_states` | Same description, different version |
| `20261217203533_fix_opportunity_review_queue_deadline_priority.sql` | `20261217203533` — `20261217203000_fix_opportunity_review_queue_deadline_priority` | Exact version; ledger name contains an additional timestamp prefix |
| `20261218035445_founder_action_approval_queue.sql` | `20261218035445` — `founder_action_approval_queue` | Exact version |
| `20261218210000_commercial_application_contract_lifecycle.sql` | `20261218182626` — `commercial_application_contract_lifecycle` | Same description, different version |
| `20261220150000_submission_operations_observability.sql` | `20261220211658` — `submission_operations_observability` | Same description, different version |
| `20261220160000_evidence_backed_portal_submission_confirmation.sql` | `20261220212025` — `evidence_backed_portal_submission_confirmation` | Same description, different version |
| `20261220170000_require_completed_handoff_for_submitted.sql` | `20261220212125` — `require_completed_handoff_for_submitted` | Same description, different version |
| `20261220180000_worker_heartbeat_and_retry_jitter.sql` | `20261220212303` — `worker_heartbeat_and_retry_jitter` | Same description, different version |
| `20261221005900_unified_submission_case_execution.sql` | `20261220222651` — `unified_submission_case_execution` | Same description, different version |
| `20261221010000_submission_case_documents_and_heartbeat.sql` | `20261220222711` — `submission_case_documents_and_heartbeat` | Same description, different version |
| `20261223201500_reconcile_canadabuys_official_csv_records.sql` | `20261223201753` — `reconcile_canadabuys_official_csv_records` | Same description, different version |
| `20261223202503_refresh_canadabuys_triage_tasks_from_verified_open_source.sql` | `20261223202503` — `refresh_canadabuys_triage_tasks_from_verified_open_source` | Exact version |
| `20261224124000_application_preparation_enablement_rpc.sql` | `20261224123741` — `application_preparation_enablement_rpc` | Same description, different version |
| `20261224232900_add_secure_sector_source_run_recorder.sql` | `20261224232900` — `add_secure_sector_source_run_recorder` | Exact version |

The table is a candidate crosswalk only. Even exact version matches need content-hash and applied-history verification. Same-description/different-version pairs must not be silently renamed or marked applied: they may represent renumbered migrations, altered SQL, or separate migration events.

## Other SQL artifacts and tracked history

A recursive read-only repository tree scan found **127 SQL files in total**, but only 62 are versioned under `supabase/migrations`. The remaining SQL files are not an ordered migration history:

- 22 files under `backend/supabase/`, including `schema.sql` and standalone scripts with comments such as “Apply in a new Supabase project's SQL Editor” or “Run once in the existing Supabase SQL Editor”.
- 29 SQL test files under `supabase/tests/`.
- 12 SQL audit/test helpers under `tools/`.
- One recovered production function definition under `docs/recovered-db/`, explicitly labelled archival source recovery only and not a migration.
- One rollback SQL file under `docs/rollback/`.

These artifacts may help explain schema provenance, but must be classified individually. A consolidated schema file, setup script, test fixture, rollback, or recovered function definition must not be replayed as a production migration.

The GitHub commit history for the `supabase/migrations` path contains 163 commits in the inspected history. Its earliest inspected commit (2026-12-17) contains only one migration file; the 2026-12-18 tree contains seven. This tracked path history does not contain the 154 migration SQL artifacts corresponding to the production ledger as of 2026-12-25. This is evidence that the original applied migration history is not present in the currently tracked migration-path history examined here; it does not prove the SQL was never stored elsewhere or applied through another controlled route.

## Why the mismatch is a release blocker

- 146 production ledger versions have no same-version SQL file in the current repository.
- 54 current repository files have no same-version entry in the production ledger.
- Only 14 descriptive-name candidates can be paired mechanically; 140 ledger descriptions have no current-file description match.
- The live ledger's latest version remains `20261225002058`, while current repository migrations extend through `20270102090000`.
- The production baseline report records five required RPCs absent from the live catalog. A ledger crosswalk alone cannot establish whether those functions are absent because migrations are unapplied, were created through other SQL paths, or have since been altered.

## Required safe reconciliation

1. Obtain a schema-only dump and complete migration ledger from the same production snapshot. Exclude application rows, secrets, credentials and personal data.
2. Recover historical migration SQL from the original repository history, archived deployment artifacts, and controlled backups. Do not synthesize missing historical SQL from current object definitions and label it original.
3. For each ledger entry, record its exact original SQL artifact, immutable content digest, source commit/artifact, dependencies and observed live-object effects. If the original artifact cannot be recovered, label it `reconstructed` or `unknown`, never `verified original`.
4. For every current-main migration, determine whether it is already represented by an applied ledger entry, is genuinely pending, duplicates a prior change, or conflicts with production. Compare actual SQL and resulting object definitions, not names alone.
5. Rebuild the production baseline in an isolated PostgreSQL 17.12 environment from the recovered applied history. Apply only the verified pending sequence there, in order.
6. Compare functions, triggers, indexes, constraints, extensions, grants, roles, RLS policies, storage policies and cron definitions with the same-snapshot production schema. Run trust-boundary and data-preservation tests.
7. Obtain independent review and explicit production-change authorization before any production migration.

## Prohibited shortcuts

- Do not replay the current migration directory wholesale.
- Do not insert ledger rows, alter migration versions, or mark migrations applied to make counts align.
- Do not cherry-pick or apply the known newer migrations individually or out of order.
- Do not infer that a missing same-version file means the migration was never applied.
- Do not treat a matching descriptive name as proof of matching SQL or schema effect.
- Do not deploy Edge Functions that depend on absent production RPCs.

## Decision

**Production baseline rehearsal remains incomplete and production migrations remain blocked.** This report records a precise inventory and candidate crosswalk only. No production SQL writes, migrations, function deployments, scheduler changes or data mutations were performed.


## Live catalog refresh — 2 January 2027, 14:20 WAT

A subsequent read-only Supabase refresh successfully returned the complete migration listing (the earlier timeout was transient):

- Live ledger listing: **154 entries**.
- Earliest returned version: `20261216024932`.
- Latest returned version: `20261225002058`.

A bounded `pg_proc` catalog query against `public` returned zero rows for each of these expected functions:

- `velora_heartbeat_source_run`
- `velora_finalize_source_run`
- `velora_list_verified_revenue_receipts`
- `velora_record_manual_revenue`
- `velora_process_paystack_webhook`

This is a direct observation of the current catalog for those exact names and the `public` schema. It confirms they are not currently present there; it does not establish whether equivalent functionality exists under another name/schema, nor does it prove which migration(s) are responsible. Do not deploy functions or run migrations that depend on these RPCs until the baseline is reconstructed and the exact dependencies are verified.

The live list result confirms the 154-entry count and latest version in the earlier inventory. It does not change the release decision: historical SQL provenance, same-snapshot schema-only dump, ordered PG17.12 rehearsal, object/privilege/RLS comparison, and independent review remain outstanding. No production writes or migrations were performed.
