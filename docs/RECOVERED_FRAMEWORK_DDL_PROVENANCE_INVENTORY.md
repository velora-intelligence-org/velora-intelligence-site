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


## Read-only production catalog and migration-ledger comparison (2026-12-27)

The connected Supabase project `gecptrxvdjwdtlktmmry` was confirmed `ACTIVE_HEALTHY`, PostgreSQL 17.12. The Supabase migration ledger contains **154 applied entries**. A read-only catalog query inspected columns, types, defaults, constraints, indexes, RLS policies and non-internal triggers for the four target tables. No DDL, DML, migration or deployment was run.

### Live catalog summary

| Table | Columns | Constraints | Indexes | RLS policies | Non-internal triggers | RLS |
|---|---:|---:|---:|---:|---:|---|
| `job_applications` | 37 | 12 | 10 | 4 | 1 | enabled |
| `sector_opportunities` | 52 | 12 | 16 | 4 | 1 | enabled |
| `sector_source_registry` | 24 | 14 | 7 | 4 | 0 | enabled |
| `velora_submission_cases` | 39 | 5 | 5 | 3 | 0 | enabled |

The catalog confirms the four tables exist with their current column types and defaults. It does **not** establish the historical sequence that created every object or prove that repository SQL bytes match the SQL applied in production.

### Applied migration ledger entries relevant to these tables

The live ledger includes:

- `20261216193004 unified_sector_opportunity_and_revenue_engine`
- `20261216201131 sector_source_run_ledger`
- `20261218151558 expand_sector_source_geographic_coverage`
- `20261218173650 global_opportunity_metadata`
- `20261219071810 remove_global_job_application_caps`
- `20261219160805 global_work_opportunity_application_queue`
- `20261220222651 unified_submission_case_execution`
- `20261220222711 submission_case_documents_and_heartbeat`
- `20261224212843 index_sector_opportunities_source_verification_probes`
- `20261224232900 add_secure_sector_source_run_recorder`

The ledger stores versions and names; it does not expose historical SQL bodies or content checksums through this inspection.

### Repository-to-production discrepancies requiring reconciliation

1. The ledger records `20261216193004 unified_sector_opportunity_and_revenue_engine`, but the expected path `supabase/migrations/20261216193004_unified_sector_opportunity_and_revenue_engine.sql` is absent from the inspected `main` tree (GitHub contents API returned 404). Code search did not locate an authoritative original `CREATE TABLE` for `sector_opportunities` or `sector_source_registry`. The live catalog is now known, but the original table-creation SQL and its full dependency order are still not recovered.
2. The source-registry additions are represented in the repository as `backend/supabase/expand_sector_source_geographic_coverage.sql`, while the production ledger records the same migration name at version `20261218151558`. This is an applied script artifact, not a canonical timestamped migration under `supabase/migrations`; confirm its exact applied contents from an authoritative backup or migration artifact before replay.
3. The opportunity metadata additions are represented as `backend/supabase/global-opportunity-metadata.sql`; the ledger records `global_opportunity_metadata` at version `20261218173650`. Again, the checked-in manual script is not by itself proof of the exact applied SQL body.
4. `backend/supabase/application-engine.sql` is the only original job-application creation script found in this inspection and explicitly says to run it once in the SQL Editor. Production has 37 columns, including later execution and source-link fields. Its exact initial execution and all intervening alterations remain unproven.
5. The repository files `20261221005900_unified_submission_case_execution.sql` and `20261221010000_submission_case_documents_and_heartbeat.sql` have the same migration names as ledger entries `20261220222651` and `20261220222711`, respectively, but the timestamps differ. The catalog shows the resulting case table and its 39 columns; the migration ledger alone cannot prove that the checked-in file contents are byte-for-byte those applied.
6. The repository file `20261218061000_link_applications_to_sector_opportunities.sql` is present, but no matching version/name appears in the inspected 154-entry production ledger. The live `source_opportunity_id` column and its FK/indexes do exist. Determine which applied migration or manual SQL operation introduced them; do not assume this repository file was applied.
7. The current live catalog has no non-internal trigger on `sector_source_registry`; `sector_opportunities` has only the `audit_sector_opportunities` activity trigger; `job_applications` has `trg_job_applications_submission_evidence`; and `velora_submission_cases` has none. The later repository trust-guard migration that adds opportunity/source-registry write guards is not present in the inspected production ledger. Do not treat that proposed protection as already active in production.

### Updated conclusion

The read-only production snapshot materially improves knowledge of the **current** four-table schema: column types, defaults, constraint/index/policy counts and active triggers are now observed directly. However, the historical DDL provenance remains incomplete and several migration timestamp/path discrepancies are now explicit.

**Current production catalog: observed. Historical migration replay: not yet reproducible.** Before PostgreSQL integration testing, recover authoritative applied SQL for the baseline and manual-script migrations, reconcile the timestamp discrepancies, and produce a dependency-ordered migration set. This work did not change the database.


## Additional historical Git recovery pass (2026-12-27)

A targeted Git-history search found commit `447484049c709d879c0f29588bed24c877ec0752`, titled **“Add unified 17-sector opportunity and revenue engine”** (16 December 2026). Inspection of the commit diff and its parent tree establishes:

- The commit adds only `global-sector-revenue-engine.html`; it does not add SQL or a migration. Its title therefore must not be treated as evidence that it introduced the production tables.
- The parent tree contains `backend/supabase/opportunity-desk.sql`, but that script creates the separate legacy `public.opportunities` table. It does not create `public.sector_opportunities` or `public.sector_source_registry`.
- The `recovery/global-opportunity-framework` branch contains `backend/supabase/global-opportunity-metadata.sql` and `backend/supabase/expand_sector_source_geographic_coverage.sql`. Inspection confirms these are `ALTER TABLE` extensions of already-existing tables; neither creates the missing baseline tables.
- The recovery branch's timestamped migration tree includes later opportunity evidence, application-linking and workflow migrations, but no baseline migration creating `sector_opportunities` or `sector_source_registry`.
- A repository-wide targeted search for the original `CREATE TABLE public.sector_opportunities` and `CREATE TABLE public.sector_source_registry` statements did not locate an authoritative baseline. A test fixture does define a simplified `sector_opportunities` table, but remains test-only evidence and is not promoted to production provenance.

This pass therefore **does not close the baseline DDL gap**. The most useful next recovery source is an authoritative Supabase schema-only backup/export or the exact SQL artifact retained by the original migration author/runner. Until such evidence is obtained, keep the replay blocked and do not synthesize a baseline from current catalog state or test fixtures.


## Current-state catalog detail for the two missing baseline tables (read-only, 2026-12-27)

A second read-only pg_catalog query captured the complete current column metadata, constraints, index definitions, policies and non-internal triggers for the two tables whose original create migrations remain missing. This is a **current-state reference snapshot**, not recovered historical DDL and not a replayable migration.

### public.sector_opportunities

- 52 columns; 12 constraints; 16 indexes; 4 RLS policies; 1 non-internal trigger.
- Columns (name: type; NOT NULL shown where applicable):
  - id: uuid NOT NULL (default gen_random_uuid()); organization_id: uuid NOT NULL; sector: text NOT NULL; opportunity_type: text NOT NULL; title: text NOT NULL.
  - buyer_or_counterparty: text; country: text; region: text; city: text; description: text; eligibility_summary: text; deadline_at: timestamptz; published_at: timestamptz.
  - source_name: text NOT NULL; source_url: text NOT NULL; evidence_excerpt: text NOT NULL; evidence_captured_at: timestamptz NOT NULL (default now()); source_record_id: text.
  - estimated_value: numeric; currency: char(3); status: text NOT NULL (default 'new'); eligibility_status: text NOT NULL (default 'unassessed'); match_score: integer NOT NULL (default 0); match_explanation: jsonb NOT NULL (default {}); duplicate_key: text NOT NULL; source_verified: boolean NOT NULL (default false).
  - assigned_to: uuid; next_action: text; next_action_at: timestamptz; created_by: uuid; created_at: timestamptz NOT NULL (default now()); updated_at: timestamptz NOT NULL (default now()).
  - opportunity_category: text; original_source_name: text; source_reference_id: text; submission_route: text; submission_url: text; qualification_requirements: text; published_value: numeric; published_currency: char(3); partnership_commission_route: text.
  - current_status_verification: text NOT NULL (default 'unverified'); current_status_checked_at: timestamptz; engagement_type: text; work_arrangement: text; eligible_countries: text[] NOT NULL (default {}); compensation_min: numeric; compensation_max: numeric; compensation_currency: char(3); payment_terms: text; country_code: text; source_provider_key: text.
- The 12 current constraints include the primary key, organization and user foreign keys, unique (organization_id, duplicate_key), sector/status/eligibility checks, 0–100 match score, non-negative estimated value, three-letter currency, and HTTPS source URL.
- Current indexes include organization/sector/status/deadline and country/sector lookup indexes, status/score queues, Grants.gov detail/status partial indexes, source-verification probe and unverified-handoff queue indexes, plus foreign-key and unique indexes.
- Current RLS policies are member-scoped select/insert/update and owner/admin delete. The only non-internal trigger is audit_sector_opportunities, which calls capture_operations_activity(). No source-rights write guard is present.

### public.sector_source_registry

- 24 columns; 14 constraints; 7 indexes; 4 RLS policies; **0 non-internal triggers**.
- Columns (name: type; NOT NULL shown where applicable):
  - id: uuid NOT NULL (default gen_random_uuid()); organization_id: uuid NOT NULL; sector: text NOT NULL; source_name: text NOT NULL; source_type: text NOT NULL; source_url: text NOT NULL.
  - access_mode: text NOT NULL (default 'manual'); terms_url: text; enabled: boolean NOT NULL (default false); health_status: text NOT NULL (default 'not_tested'); last_checked_at: timestamptz; last_success_at: timestamptz; last_error: text; notes: text; created_by: uuid; created_at: timestamptz NOT NULL (default now()); updated_at: timestamptz NOT NULL (default now()).
  - coverage_scope: text NOT NULL (default 'unspecified'); country_codes: text[] NOT NULL (default {}); language_codes: text[] NOT NULL (default {}); rights_status: text NOT NULL (default 'unreviewed'); permitted_fields: text[] NOT NULL (default {}); refresh_interval_minutes: integer; rate_limit_policy: text.
- The 14 current constraints include primary/foreign keys, unique (organization_id, source_name, source_url), and checks for access mode, coverage scope, country-code array format, health status, rights status, sector, source type, HTTPS source URL/terms URL, and positive refresh interval.
- Current indexes include organization/sector/enabled, organization/coverage/rights, country and language GIN indexes, creator FK and unique/primary-key indexes.
- Current RLS policies are member-scoped select/insert/update and owner/admin delete. There are no non-internal triggers, so the proposed registry write guard remains absent from the live catalog.

### Snapshot limitations and next action

The catalog query reads PostgreSQL system catalogs only; it does not read application rows or change database state. It captures current columns, types, nullability, defaults, constraints, indexes, policies and triggers, but not the historical SQL text, original object introduction timestamps, prior definitions, grants/ownership, or the exact SQL body recorded by Supabase's migration runner. The two snapshots must not be turned into CREATE TABLE statements and labeled as the original baseline.

**Next gate remains unchanged:** recover the authoritative schema-only export or original applied SQL and reconcile it against this current-state snapshot. Only then can an ordered disposable PostgreSQL replay be considered.


## Effective table privileges and RLS boundary inspection (read-only, 2026-12-27)

A further read-only catalog inspection checked both raw table ACLs and PostgreSQL's effective `has_table_privilege` results for `anon`, `authenticated`, `service_role` and `postgres`. It also retrieved the exact current RLS policy expressions and the definition/security attributes of the only non-internal trigger function on these two tables.

### Effective privileges

| Role | Table | SELECT | INSERT | UPDATE | DELETE | TRUNCATE | REFERENCES | TRIGGER |
|---|---|---:|---:|---:|---:|---:|---:|---:|
| anon | sector_opportunities | no | no | no | no | **yes** | yes | yes |
| anon | sector_source_registry | no | no | no | no | **yes** | yes | yes |
| authenticated | sector_opportunities | yes | yes | yes | yes | **yes** | yes | yes |
| authenticated | sector_source_registry | yes | yes | yes | yes | **yes** | yes | yes |
| service_role | both | yes | yes | yes | yes | yes | yes | yes |
| postgres | both | yes | yes | yes | yes | yes | yes | yes |

These are effective database-role privileges reported by PostgreSQL, not merely a visual interpretation of the ACL string. In particular, both `anon` and `authenticated` have the `TRUNCATE` privilege on both tables. PostgreSQL row-level security does not filter or authorize `TRUNCATE`; it is a table-level operation. Thus RLS policies alone do not provide a complete privilege boundary for these tables.

The `anon` role does not have SELECT, INSERT, UPDATE or DELETE on either table in the effective privilege check, but it does have TRUNCATE, REFERENCES and TRIGGER. The `authenticated` role has all checked table privileges, including TRUNCATE, while its row-level SELECT/INSERT/UPDATE/DELETE access is additionally filtered by the policies below. Do not infer from this database-level grant alone that the PostgREST REST interface accepts a direct TRUNCATE request: reachable exposure also depends on exposed RPC functions and execution context. That API-path review remains outstanding.

### Current RLS policy expressions

Both tables have RLS enabled but `relforcerowsecurity = false`.

- SELECT: `private.is_org_member(organization_id)`.
- INSERT: `private.is_org_member(organization_id) AND created_by = auth.uid()`.
- UPDATE: `private.is_org_member(organization_id)` as both USING and WITH CHECK; it is not restricted to the creator.
- DELETE: `private.is_org_member(organization_id, ARRAY['owner','admin'])`.

The current policies therefore provide organization-membership scoping for ordinary row operations, with owner/admin restriction for DELETE. They do not restrict UPDATE to `created_by`, and they do not govern TRUNCATE.

### Trigger/function boundary

- `sector_opportunities` has one non-internal trigger, `audit_sector_opportunities`, calling `public.capture_operations_activity()`.
- `sector_source_registry` has no non-internal trigger.
- The current `capture_operations_activity()` function is owned by `postgres`, is not SECURITY DEFINER, and has an empty search path. It writes an activity event from the row operation; it is an audit function, not a source-rights authorization guard.
- No source-rights or activation write-guard trigger was found on either table.

### Security disposition

**Confirmed current-state privilege gap:** both API roles have TRUNCATE privilege on both tables; RLS does not mitigate this operation. The authenticated role also has broad table-level DML grants, with row operations relying on RLS. This warrants an independent security review of role grants, exposed RPC functions and schema privileges before any production activation or source-registry write path is trusted.

No privileges, policies, triggers, functions, rows or schema objects were changed. Do not apply a revoke/grant migration based solely on this inventory; prepare and review a narrowly scoped least-privilege remediation, test it against the actual API/RPC surface in an isolated environment, and obtain explicit production authorization before applying it.


### Exposed-function cross-check (read-only, current catalog)

An earlier bounded scan reported 11 source references, but its EXECUTE-grant summary was incomplete. A subsequent direct catalog query of every SECURITY DEFINER function in `public` that references either target table returned 10 functions. PostgreSQL effective privilege checks show that all 10 are executable by `authenticated` and none by `anon`. Their definitions set an empty search path and all explicitly reject a null `auth.uid()`. The functions include run recording, queue claim/heartbeat/report operations, queue metrics, and submission-case synchronization. The inspected definitions did not contain a TRUNCATE statement or apparent dynamic SQL pattern. Several perform scoped inserts/updates, so they remain privileged write surfaces requiring per-function authorization and tenant-scope review.

The current query is a bounded SECURITY DEFINER inventory, not a complete proof of all API exposure: schema USAGE, PostgREST configuration, other schemas, invoker-context functions, dynamic SQL beyond simple text markers, indirect function calls and operational credentials must also be reviewed. It does not remove the excessive table-level TRUNCATE grants. Keep the privilege gap open until least-privilege grants and the full exposed API surface are independently reviewed.


### Default privileges and schema-level cross-check

The same catalog pass inspected default ACLs for the `public` schema and schema privileges:

- For objects created by `supabase_admin`, the current default ACL for new public tables grants `anon` and `authenticated` `SELECT/INSERT/UPDATE/DELETE/TRUNCATE/REFERENCES/TRIGGER/MAINTAIN`; `service_role` receives the same table privileges.
- For objects created by `postgres`, the default ACL grants `anon` and `authenticated` `TRUNCATE/REFERENCES/TRIGGER/MAINTAIN` (but not SELECT/INSERT/UPDATE/DELETE); `service_role` is not present in that default table ACL.
- `anon` and `authenticated` have USAGE but not CREATE on the `public` schema. This means their table-level TRIGGER/REFERENCES grants do not by themselves give them permission to create public-schema objects; the TRUNCATE and MAINTAIN grants remain effective table privileges.
- Effective `has_table_privilege` checks confirm `MAINTAIN` is true for `anon`, `authenticated`, `service_role` and `postgres` on both target tables.

This reveals a broader default-privilege concern, not just a grant on these two tables. The default ACLs are owner-specific: any remediation must account for both `postgres` and `supabase_admin` object creation paths, and any future migration or platform-managed grant changes. Do not assume a one-time table-level REVOKE will remain effective for future tables or be sufficient for the entire public schema.


## Authoritative schema-export recovery procedure (2026-12-27)

Supabase's current documentation identifies the supported CLI route for a schema-only export:

```sh
supabase db dump --remote="[DATABASE_CONNECTION_STRING]" -f schema.sql
```

This invokes the Supabase-filtered `pg_dump` path and exports schema definitions without application table data. Do not use a raw `pg_dump` command as a substitute. The connection string is available from the project's Dashboard **Connect** dialog; treat it as a secret and do not paste it into GitHub, chat, issue comments, or logs.

Operational constraints for this recovery:
- The connected Supabase MCP interface exposes catalog reads and migration-ledger listing, but no schema-dump/export operation. The export therefore cannot be performed through the currently available database connector.
- The CLI command requires a CLI-capable environment (the Supabase CLI uses Docker for its dump workflow). No such authenticated shell/CLI session is currently connected here.
- Export only `schema.sql`; do not create a data dump, roles dump, or include application rows for this provenance task.
- Preserve the original export unchanged and record its SHA-256, export date, project ref, Postgres version, and CLI version in the review record. Store it in a private, access-controlled location; do not commit a full project schema dump to a public repository.
- Compare the exported definitions with the existing read-only catalog snapshot and the 154-entry migration ledger. The export establishes current schema, not historical migration SQL or the original introduction order. It must not be relabeled as the missing baseline migration.
- For historical provenance, separately recover the exact applied SQL artifacts or a trustworthy source-control/archive copy from the migration author/runner. A current schema export cannot prove those historical bytes.

**Gate:** obtain a schema-only export through an authenticated CLI environment, then review it privately and extract only the relevant object definitions and dependency evidence into the repository. No production changes are needed or authorized for this step.


## Additional privilege verification: non-RLS table privileges (2026-12-27)

A follow-up read-only catalog check used PostgreSQL `has_table_privilege` for each target table and role. This resolves the earlier ACL-letter ambiguity:

| Table | Role | SELECT | INSERT | UPDATE | DELETE | TRUNCATE | REFERENCES | TRIGGER | MAINTAIN |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sector_opportunities | anon | no | no | no | no | **yes** | yes | yes | yes |
| sector_opportunities | authenticated | yes | yes | yes | yes | **yes** | yes | yes | yes |
| sector_source_registry | anon | no | no | no | no | **yes** | yes | yes | yes |
| sector_source_registry | authenticated | yes | yes | yes | yes | **yes** | yes | yes | yes |

The `service_role`, `postgres`, and `supabase_admin` roles also have all listed privileges, as expected for their elevated operational roles.

**Security significance:** PostgreSQL row-level security does not govern `TRUNCATE`, `REFERENCES`, or `TRIGGER` privileges. Therefore the RLS policies on these tables do not constrain a role that has direct SQL capability and the table-level `TRUNCATE` grant. The observed grants are broader than ordinary row-scoped access and should be treated as a high-priority privilege-hardening finding. The `MAINTAIN` privilege is also present and should be assessed against the supported PostgreSQL 17 behavior and operational need.

**Scope qualification:** This catalog check proves the database role grants, not that the public PostgREST interface exposes a TRUNCATE operation. Do not claim an unauthenticated REST endpoint can truncate these tables. It does establish that RLS is not a sufficient control for any execution path that can issue SQL as `anon` or `authenticated` (for example, a direct SQL connection or an unsafe privileged function path).

**Related default-privilege finding:** The current `public` default ACLs for both `postgres` and `supabase_admin` grant broad table privileges to API roles. The `supabase_admin` defaults additionally grant sequence and function privileges to `anon`, `authenticated`, and `service_role`. This means reviewing only the two existing table ACLs is insufficient; remediation must examine owner-specific default privileges and every object-creation path.

**Required remediation design (not applied):**
1. Establish the intended least-privilege matrix for API roles, separately for SELECT/INSERT/UPDATE/DELETE and non-RLS privileges.
2. Revoke unnecessary `TRUNCATE`, `REFERENCES`, `TRIGGER`, and `MAINTAIN` grants on both tables from `anon` and `authenticated`; verify whether any other public tables have the same grants.
3. Review and narrow the `postgres` and `supabase_admin` default ACLs, preserving only platform-required defaults and explicitly approved application behavior.
4. Add regression checks for current table grants, default ACLs, and RLS policies to the isolated PostgreSQL security suite.
5. Validate all changes in a disposable/non-production database before proposing any production migration.

No grants, default privileges, RLS policies, table data, or schema objects were changed by this audit. This finding is a catalog observation and remediation proposal, not evidence that exploitation occurred.


## Public-table privilege census and SECURITY DEFINER follow-up (read-only, 2026-12-27)

A database-wide catalog census checked effective privileges on all **150 ordinary/partitioned tables** in schema `public` for `anon`, `authenticated`, and `service_role`. It counted tables with each privilege, rather than assuming every object had the same ACL.

| Role | Public tables | SELECT | INSERT | UPDATE | DELETE | TRUNCATE | REFERENCES | TRIGGER | MAINTAIN |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| anon | 150 | 4 | 0 | 0 | 0 | **68** | **68** | **68** | **68** |
| authenticated | 150 | 126 | 118 | 109 | 90 | **87** | **87** | **87** | **87** |
| service_role | 150 | 32 | 25 | 25 | 15 | 150 | 150 | 150 | 150 |

This confirms that the non-RLS privilege pattern is widespread. In particular, 68 public tables grant all four checked non-RLS privileges to `anon`, and 87 grant them to `authenticated`. This does not mean every table has a public REST route or that these operations are callable through PostgREST; it is an effective PostgreSQL privilege census only. RLS is enabled on the inspected tables, but it does not govern TRUNCATE, REFERENCES, TRIGGER or MAINTAIN.

### SECURITY DEFINER functions

A separate query found 10 public-schema SECURITY DEFINER functions referencing either `sector_opportunities` or `sector_source_registry`. All are owned by `postgres`, set an empty search path, are executable by `authenticated`, and are not executable by `anon`. Their definitions all check for a non-null `auth.uid()`; the inspected source did not contain TRUNCATE or an apparent dynamic-SQL execution pattern. These functions are privileged write/read paths and still need a per-function review of membership, ownership, row scope, and input validation. This finding is deliberately narrower than a complete PostgREST/RPC exposure assessment.

### Corrected function-scan statement

This census supersedes the earlier sentence in the preceding section that said only `velora_sync_submission_cases()` was executable by `authenticated`. The fresh effective privilege query shows all 10 matching SECURITY DEFINER functions have authenticated EXECUTE, while none has anon EXECUTE. The source scan did not identify a TRUNCATE statement in those definitions. The previous summary was incomplete and should not be relied upon.

### Disposition

Treat this as a public-schema privilege-hardening workstream, not a targeted two-table fix. The next safe engineering step is an isolated PostgreSQL test fixture that captures the intended role/table privilege matrix and owner-specific default ACL behavior. Before writing a revoke migration, enumerate application dependencies on every affected grant, review the Supabase platform-managed defaults with the project owner, and validate API/RPC behavior in a disposable environment. No production privileges, default ACLs, functions, policies, rows, or schema objects were changed by this census.


## Supabase default-privilege interpretation and execution-path correction (2026-12-27)

This section supersedes any earlier wording in this inventory that treats the `supabase_admin` default ACL as an application-owned setting that should be revoked, or implies that `anon` and `authenticated` can connect directly to PostgreSQL.

### Platform documentation

Supabase's current documentation distinguishes the defaults by object creator:

- [Securing your API: default privileges and revocation](https://supabase.com/docs/guides/api/securing-your-api) explains that when automatic table exposure is disabled, the non-RLS table privileges `TRUNCATE`, `REFERENCES`, `TRIGGER`, and (PostgreSQL 17+) `MAINTAIN` can still remain in default privileges. The Data API does not use those privileges directly, although SQL executing under an API role may.
- [Supabase Postgres roles](https://supabase.com/docs/guides/database/postgres/roles) documents `anon` and `authenticated` as PostgREST execution roles, not direct-login database users.
- [Supabase KB: supabase_admin default privileges](https://supabase.com/kb/troubleshooting/cant-change-the-default-privileges-of-supabase_admin-in-the-public-schema-448af9) explains that `supabase_admin` owns platform-managed defaults and these are not an application-level default-ACL remediation target.
- [Database functions security guidance](https://supabase.com/docs/guides/database/functions) recommends `SECURITY INVOKER` by default and careful review of every `SECURITY DEFINER` function, including explicit authorization and execution grants.

### Additional live catalog verification

A read-only owner-attribution query found that all **150 inspected public ordinary/partitioned tables are owned by `postgres`**. The effective privilege counts by owner therefore remain:

| API role | Tables owned by postgres | TRUNCATE | REFERENCES | TRIGGER | MAINTAIN |
|---|---:|---:|---:|---:|---:|
| anon | 150 | 68 | 68 | 68 | 68 |
| authenticated | 150 | 87 | 87 | 87 | 87 |
| service_role | 150 | 150 | 150 | 150 | 150 |

The `postgres` default ACL currently includes `D`, `x`, `t`, and `m` for `anon` and `authenticated` on new public tables, while the default ACL does not grant ordinary row CRUD to those roles. This is consistent with Supabase's documented behavior when automatic exposure of new tables is disabled: the residual non-RLS privileges may remain. The variation in effective grants on existing tables shows that per-object ACLs have also been changed on some tables.

The `supabase_admin` default ACL is present in the catalog, but none of the 150 inspected public tables is currently owned by `supabase_admin`. Do not propose changing its platform-managed defaults. If a future public object is created by that role, treat its grants as platform-managed and escalate through supported Supabase guidance rather than issuing speculative ALTER DEFAULT PRIVILEGES statements.

A separate read-only scan of public `SECURITY INVOKER` function definitions found no candidate containing the literal patterns `TRUNCATE`, `EXECUTE`, or `format(`. This is a bounded text scan, not proof that no unsafe execution path exists: indirect calls, obfuscated/dynamically assembled SQL, other schemas, extension functions and other execution contexts remain outside its coverage.

The ten previously identified `SECURITY DEFINER` functions that reference the two opportunity tables are owned by `postgres`, executable by `authenticated`, not executable by `anon`, set an empty search path, and explicitly reject a null `auth.uid()`. Because they execute with the owner's privileges, their internal table operations do not run with the caller's table grants. They still require independent per-function review for tenant/ownership predicates, argument validation, and indirect calls; the catalog grants alone do not establish a vulnerability.

### Corrected remediation boundary

1. Do not attempt to change `supabase_admin` platform-managed defaults.
2. Review and, if approved, narrow only the `postgres`-owned default privileges using Supabase's documented procedure. Preserve the intended explicit per-table Data API grants; default ACL changes affect future objects only.
3. For existing tables, derive a per-table least-privilege matrix from actual application routes and policies before revoking any grants. Do not blanket-revoke ordinary row permissions.
4. Test the post-change `postgres` defaults and a newly created postgres-owned probe table in an isolated PostgreSQL 17/Supabase environment. Separately test actual PostgREST/RPC reachability; do not infer it from `has_table_privilege`.
5. Do not claim an exploit path unless a reachable execution route is demonstrated in a disposable environment.

No production privileges, default ACLs, functions, policies, rows, or schema objects were changed by this follow-up.


## Existing-table privilege and RLS census (read-only, 2026-12-27)

A second catalog pass examined effective ordinary row privileges and RLS state for all 150 public ordinary/partitioned tables. It did not inspect application rows.

| Finding | anon | authenticated |
|---|---:|---:|
| Tables with RLS enabled | 150 | 150 |
| Tables with RLS disabled | 0 | 0 |
| Tables with at least one ordinary row privilege (SELECT/INSERT/UPDATE/DELETE) | 4 | 126 |
| Tables with TRUNCATE | 68 | 87 |
| Tables with ordinary row privileges but no RLS | 0 | 0 |

The four tables where `anon` has ordinary row access are read-only SELECT grants, each paired with a SELECT policy:
- `marketplace_project_briefs`
- `marketplace_provider_profiles`
- `marketplace_service_offerings`
- `store_products`

The authenticated role's 126-table row-grant footprint is not itself a finding of over-permission: all 150 tables have RLS enabled, and effective access depends on both GRANTs and applicable policies. The existing-table review must therefore compare each grant to its table's RLS policies and actual product/API call paths. A policy alone does not confer SQL privileges; conversely, a GRANT does not bypass RLS for ordinary row operations.

The two opportunity framework tables and `job_applications` have authenticated SELECT/INSERT/UPDATE/DELETE grants and four member-scoped RLS policies (select/insert/update member, delete owner/admin). `velora_submission_cases` has authenticated SELECT/INSERT/UPDATE grants and creator-plus-organization-member policies; it has no DELETE policy in the inspected policy set. These ordinary row access paths should be preserved unless a separate route/function analysis demonstrates they are unnecessary.

**Immediate priority:** investigate the 68 anon and 87 authenticated existing-table TRUNCATE grants, plus the corresponding REFERENCES/TRIGGER/MAINTAIN grants, by ACL provenance and callable route. Do not blanket revoke authenticated CRUD or public SELECT. For each candidate table, record its owner, explicit ACL, default-ACL contribution, RLS state, policy commands, API exposure, and any RPC/edge-function dependency before a proposed change.

This census does not prove any PostgREST TRUNCATE endpoint or exploit. It also does not establish that every policy is correctly tenant-scoped; policy predicates and function call paths require separate review.

No production grants, policies, data, or schema objects were changed.
