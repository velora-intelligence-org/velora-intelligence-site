# Recovered framework: production DDL provenance and migration-order inventory

**Status:** read-only repository provenance audit; not a schema reconstruction or migration.
**Branch:** `integration/recovered-framework-ddl-provenance-inventory`
**Parent:** PR #127 head `9baf33bcb5828689e419f22ef22413d85e79b41e`
**Audit date:** 2026-12-27

## Executive finding

The repository contains useful additive migrations and application/query references for the four canonical tables, but the checked-in migration history inspected for this follow-on does **not** establish a complete, ordered baseline DDL for:

- `public.sector_opportunities`
- `public.sector_source_registry`
- `public.job_applications`
- `public.velora_submission_cases`

Consequently, a disposable PostgreSQL integration run cannot yet be described as a faithful replay of the production schema. Do not fill the gaps from UI selects, importer payloads, test fixtures, or assumptions. First recover the authoritative original DDL and its dependency order, then compare it with the live catalog through a separately authorized read-only inspection.

## Evidence inventory

| Object | Checked-in evidence located | What it establishes | What remains unproven |
|---|---|---|---|
| `sector_opportunities` | Additive migration `20261218061000_link_applications_to_sector_opportunities.sql`; trust-guard migration `20261226200000_protect_opportunity_verification_and_source_rights.sql`; snapshot/reset migration `20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql`; importer and UI queries | Later migrations assume the table exists and refer to fields such as `id`, `organization_id`, `source_verified`, `current_status_verification`, `current_status_checked_at`, `eligibility_status`, `eligible_countries`, `deadline_at`, `status`, and `updated_at`. Importers show additional write fields. | Original create statement, complete column types/defaults/nullability, all constraints/indexes/triggers, initial RLS policies/grants, and exact introduction order for every field. |
| `sector_source_registry` | Trust-guard migration `20261226200000_protect_opportunity_verification_and_source_rights.sql`; snapshot/reset migration `20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql`; geographic expansion script `backend/supabase/expand_sector_source_geographic_coverage.sql`; importer upserts and UI queries | Later code expects identity, rights, activation, health, coverage and refresh-policy fields. The trust guard blocks ordinary-member writes to protected rights/activation fields and resets member-created entries to unreviewed/disabled defaults. | Original create statement, complete original columns/types/constraints/indexes/triggers, original RLS/grants, and whether the geographic expansion script was applied before or after the migration sequence. |
| `job_applications` | Legacy manual script `backend/supabase/application-engine.sql`; additive migration `20261218061000_link_applications_to_sector_opportunities.sql`; durable browser queue migration `20261220231500_durable_browser_execution_queue.sql`; unified submission migration `20261221005900_unified_submission_case_execution.sql` | The manual script defines an initial application table linked to legacy `opportunities`, with organisation/user ownership, draft and route fields, status checks, indexes and RLS. The later migration adds `source_opportunity_id` referencing `sector_opportunities(id)`. | Whether the manual script is the exact production baseline, whether it was run once or edited over time, all intermediate alterations, and the full current schema including later columns such as `tailored_cv_draft`, `supporting_document_ids`, `submission_route_verified` and adapter fields. |
| `velora_submission_cases` | Migration `20261221005900_unified_submission_case_execution.sql`; follow-up `20261221010000_submission_case_documents_and_heartbeat.sql`; observability migration `20261220150000_submission_operations_observability.sql` | The 21 December migration creates the normalized case table, five application categories, lifecycle states, unique idempotency key, HTTPS route constraint, creator/org membership RLS and sync/claim/report functions. The 21 December follow-up extends document and heartbeat behavior. | Exact prerequisite schema and function dependencies at migration time, complete later alterations, trigger/grant state and confirmation that the checked-in migration sequence matches production. |

## Confirmed migration dependencies and ordering constraints

1. `20261218061000_link_applications_to_sector_opportunities.sql` alters the pre-existing `job_applications` table and references the pre-existing `sector_opportunities(id)`. It also creates source-opportunity indexes and performs an organisation-scoped URL backfill. Both referenced tables and their prerequisite columns must exist first.
2. `20261221005900_unified_submission_case_execution.sql` creates `velora_submission_cases`, then defines a sync function that reads from `job_applications`, `global_funding_applications`, `commercial_applications`, `sector_opportunities`, and `supplier_sourcing_leads`. Those tables and every referenced column must exist before the function can be created or executed.
3. `20261221010000_submission_case_documents_and_heartbeat.sql` extends the submission-case document/heartbeat workflow and references the existing application, funding, and case records. Its full prerequisites must be verified from the complete file and earlier migration order.
4. `20261226200000_protect_opportunity_verification_and_source_rights.sql` assumes the opportunity and source-registry tables and their protected fields already exist. It installs write guards and an owner evidence-review function; it is not a baseline table-creation migration.
5. `20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql` snapshots and resets existing opportunity/source-registry values. It is data-changing and must never be run against production merely to make a test fixture pass. Its dependencies include the source/opportunity tables, organisation ownership, and the guard function used by immutable snapshot triggers.

## Provenance cautions

- `backend/supabase/application-engine.sql` explicitly says “Run once in the existing Supabase SQL Editor.” It is a legacy/manual setup artifact, not evidence by itself of a reproducible migration-ledger entry or the exact current production definition.
- `supabase/tests/opportunity_verification_write_guards_test.sql` contains test fixture DDL for the source registry. Fixture definitions are not authoritative production DDL.
- UI selects, importer upsert payloads, generated docs and Edge Function queries are evidence that code expects particular fields; they are not proof of full SQL types, defaults, constraints, indexes, triggers, privileges or migration order.
- A previous live-state report records that these tables exist and that RLS was enabled on inspected tables. That is a point-in-time operational report, not a substitute for a schema dump or migration ledger.
- The repository contains legacy/manual SQL artifacts alongside timestamped migrations. Do not replay every SQL file alphabetically or treat the directory as a complete ordered schema history.

## Required recovery work before PostgreSQL integration tests

1. Retrieve the complete production migration ledger and authoritative schema-only DDL for the four tables and all referenced prerequisite tables/functions. Use read-only access; do not apply migrations.
2. Identify which manual SQL scripts were actually applied, their exact versions, and whether equivalent changes are already represented in the migration ledger.
3. Build a dependency graph for tables, columns, enums/domains, functions, triggers, indexes, RLS policies and grants. Record each object's first introduction and subsequent alterations.
4. Compare the reconstructed schema with the checked-in migration sequence and the live catalog. Record every mismatch; do not silently repair it.
5. Only after the inventory is complete, build a disposable PostgreSQL fixture from the exact ordered migration set and test migrations, RLS, privileges, triggers and RPC behavior there.
6. Keep source activation, scheduled requests, external submission, production SQL, deployment and merges outside this exercise.

## Current decision

**Schema reconstruction: incomplete. PostgreSQL replay: not yet safe to claim.**

This audit changes documentation only. It does not connect to Supabase, export production data, execute SQL, change staging/production, activate sources, submit applications, merge PRs or deploy the website.
