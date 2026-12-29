# World Bank Provenance and TED Registry-Health Correction — Draft Implementation Review

**Date:** 2026-12-26  
**Pull request:** #103 — draft/open; do not merge or deploy from this audit alone.  
**Supabase project:** `gecptrxvdjwdtlktmmry`

## What changed on the PR branch

The tracked TED and World Bank Edge Function files were first compared with the deployed function versions. Both repository copies were stale relative to the deployed sources (TED v14 and World Bank v17). The branch files were synchronized from the deployed source snapshots before applying the focused corrections below. This avoids patching obsolete implementations.

### TED — `supabase/functions/velora-scheduled-ted-discovery/index.ts`

- Removed the early registry upsert that set `enabled=true` and `health_status=healthy` before opportunity persistence.
- Registry health is now updated only after opportunity batches, iteration-state update and successful source-run finalization.
- The health update is an UPDATE scoped to the existing organization/source/endpoint row and requires `enabled=true` plus `rights_status='open_data'`.
- It does not create a registry row, re-enable a source, or rewrite administrator-controlled rights.
- The catch path no longer upserts a disabled/degraded registry row for every possible failure. Internal database/persistence failures therefore do not masquerade as publisher outages or mutate the permission gate.
- A publisher fetch/HTTP/response-validation failure may set health to degraded, but only behind an explicit `publisherFetchFailed` guard; it never disables the source.
- If the registry permission gate changes before finalization, the health update affects no row and the invocation fails closed.

### World Bank — `supabase/functions/velora-scheduled-worldbank-discovery/index.ts`

- Opportunity parsing now deduplicates notice IDs within the fetched batch.
- The importer constructs structured provenance evidence from the stored row values: notice ID, title and source URL.
- Only URLs under the official `https://projects.worldbank.org/` host prefix are sent to the provenance RPC. Other HTTPS links may remain stored but are not marked as World Bank-hosted evidence.
- The RPC call now uses `p_notices` (JSONB) and occurs after opportunity persistence and the successful source-run ledger update.
- The run summary does not claim provenance count before the RPC has completed.
- The response describes ID/title/URL comparison rather than asserting a title match based on ID alone.

## Draft database correction

Draft SQL is in `docs/drafts/worldbank_source_provenance_rpc.sql`, deliberately outside `supabase/migrations` because a local Supabase CLI migration-generation workflow was not available in this session. It is not an applied migration.

The draft:
- Adds `public.mark_worldbank_source_verified(jsonb)`.
- Requires a JSON array with unique IDs, non-empty IDs/titles/URLs, and official World Bank HTTPS URLs; caps a batch at 15,000.
- Matches fixed organization, fixed source name, source record ID, exact official URL, and normalized title (trimmed, whitespace-collapsed, case-insensitive).
- Sets `source_verified=true` only for rows meeting every predicate.
- Generates `checked_at` server-side.
- Uses `SECURITY DEFINER` with empty `search_path` and schema-qualified references.
- Revokes the legacy ID-only RPC from `service_role` and public client roles, then grants the new JSONB RPC only to `service_role`.

**Transition behavior:** applying the draft SQL before deploying the updated World Bank Edge Function intentionally causes the old importer call to the legacy signature to fail closed. Coordinate the migration and function deployment in a controlled maintenance window. Do not leave the two versions mismatched.

## Regression coverage added

`supabase/tests/worldbank_source_provenance_rpc_test.sql` contains 13 pgTAP assertions covering:
- RPC existence, SECURITY DEFINER and empty search path;
- anon/authenticated denial and service-role-only execution;
- revocation of the legacy ID-only signature;
- empty-batch behavior;
- positive normalized-title + exact-URL match;
- negative title mismatch and URL mismatch;
- preservation of unassessed applicant eligibility.

The test is intended to run after the draft SQL has been installed in an isolated local test database. It has **not** been run in this session.

`supabase/tests/source_importer_ordering_test.ts` adds four Deno source-level regression tests for TED ordering/permission-field preservation and World Bank provenance call ordering. Run with `deno test --allow-read supabase/tests/source_importer_ordering_test.ts`. Deno was not available in this session, so this test file was committed but not executed. No production DDL or data was changed.

## Required verification before merge/deployment

1. Generate a proper timestamped migration using the repository's Supabase CLI workflow; move the reviewed SQL from `docs/drafts` into `supabase/migrations`.
2. Run the migration on an isolated local database and execute `supabase test db`; require all 13 pgTAP assertions to pass.
3. Run `deno test --allow-read supabase/tests/source_importer_ordering_test.ts` and require all four source-level assertions to pass.
4. Run TypeScript/Deno checks for both updated Edge Functions.
5. Verify the new RPC's owner, empty search path and effective grants in the local database; run Supabase security advisors.
6. Review the deployment sequence and confirm the World Bank importer is not left running with an incompatible RPC signature.
7. Only then request review. Production migration, Edge Function deployment, scheduler invocation and live publisher fetch remain separate gated actions.

## Explicit non-actions

- No SQL was applied to Supabase.
- No Edge Function was deployed.
- No live publisher API was called.
- No registry permission, health or opportunity row was changed.
- No PR merge, production release or scheduler run occurred.



## Read-only production schema compatibility check — 2026-12-26

A read-only inspection of the connected PostgreSQL 17 project confirmed the fields used by the draft RPC and fixtures are compatible with the current `public.sector_opportunities` table:

- `match_explanation` is non-null `jsonb`, default `{}`; the draft's `jsonb_set` update is type-compatible.
- `source_record_id`, `source_url`, `source_name`, `title`, `organization_id`, `source_verified` and `updated_at` exist with the expected types.
- `eligibility_status` is non-null text, defaults to `unassessed`, and its check constraint accepts `unassessed`.
- The fixture's `public_sector` sector is allowed; `source_url` must begin with HTTPS, which all fixtures satisfy. The intentionally mismatched example URL is still HTTPS and therefore valid as a negative provenance case.
- The organization/source-record/duplicate-key fields used by the test align with the table's existing unique constraint on `(organization_id, duplicate_key)`.

The production database does **not** currently have the `pgtap` extension installed (only `plpgsql` was returned by the read-only extension check). This is not a reason to install pgTAP in production. The test must install/use pgTAP only in the isolated local test database.

The live database still exposes only the legacy function signature `mark_worldbank_source_verified(text[], timestamptz)`, with `SECURITY DEFINER` and `search_path=public, pg_temp`. The JSONB overload and its grants are not installed. The read-only inspection made no database changes.

Local Supabase CLI, Deno and Docker executables were not available in the current execution environment. Consequently, no migration was generated, and no local database, pgTAP, Deno or Edge Function type-check test was run. The PR remains draft pending those checks.


## Branch-versus-deployed source and CI status — 2026-12-26

A fresh read-only fetch compared the two corrected branch Edge Function files with the currently deployed Supabase source snapshots:

- TED branch source: 18,300 characters; deployed snapshot: 17,746 characters.
- World Bank branch source: 12,452 characters; deployed snapshot: 11,778 characters.
- Both branch files differ from their deployed snapshots, confirming these corrections remain branch-only.

Static source assertions passed for:
- TED publisher-fetch failure tracking; health finalization after source-run success; no importer assignment of `enabled=true` or `rights_status`; and explicit rechecks of `enabled=true` and `rights_status='open_data'`.
- World Bank JSONB evidence parameter; notice-ID deduplication; official World Bank project URL filtering; provenance RPC after successful run-ledger finalization; and absence of the legacy `p_notice_ids` argument.

These are source-pattern/order checks only. They are **not** a TypeScript/Deno compile, runtime test, publisher integration test, or proof of correct live behavior.

GitHub commit-status inspection for this documentation commit returned one failed status from Vercel: `Deployment rate limited — retry in 24 hours`. The commit had zero GitHub Actions check runs. This is a deployment-rate-limit blocker, not a code test result. No deployment was attempted by this audit.

Next gate remains local TypeScript/Deno validation plus isolated pgTAP execution. Only after those pass should the RPC migration and Edge Function deployment be scheduled together with a verified compatibility window.


## CI trigger and local-runner recheck — 2026-12-26

A further read-only inspection of `.github/workflows/site-validation.yml` found that its `pull_request` trigger is restricted to PRs targeting `main`; its `push` trigger is restricted to `main` and `reconcile/outbound-safety-from-main`. PR #103 currently targets `feature/global-country-sector-platform-channel-coverage`, not `main`. Therefore this workflow is not expected to run for PR #103 in its current dependency-chain configuration. This explains why the latest PR head has zero GitHub Actions check runs; it is not evidence that the importer tests passed or failed.

The existing `validate-source` job already provisions Deno v2 and runs several Deno tests, but it does not include `supabase/tests/source_importer_ordering_test.ts` or type-check the two corrected TED/World Bank importer files. To obtain authoritative CI evidence, the workflow trigger and test commands must be introduced on a branch from which GitHub will load the workflow (normally the PR base/default branch), then the importer test and both function checks must be added. A workflow edit made only on PR #103's head cannot be relied on to bootstrap its own pull-request run.

The container runtime was also checked independently: Node.js 22 and npm are present; Deno, Docker, Supabase CLI, psql and pg_prove are absent. No dependencies were installed and no local test or database was started. This remains a tooling/CI trigger gap, not a passing test result.


## CI workflow correction — 2026-12-26

Updated the workflow on PR #103's base branch, `feature/global-country-sector-platform-channel-coverage`, rather than only on PR #103's head. The pull-request trigger now includes that exact base branch. The existing validation job now also runs:
- `deno check --no-lock` against the corrected TED and World Bank importer Edge Functions.
- `deno test --no-check supabase/tests/source_importer_ordering_test.ts`.

This is a CI configuration change only. It does not deploy either function, apply the draft RPC/migration, or modify production. The workflow change is committed to the base branch in commit `750fd1d5a6456d89589fb5445c9de9e5091d0c47`. A follow-up commit on the PR head is being used to refresh the open PR so GitHub can evaluate the newly available base-branch workflow. Actual CI results must still be inspected before calling any test passed.
