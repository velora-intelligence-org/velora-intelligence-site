# Follow-up source-path mapping: CanadaBuys and scheduled-source references

**Baseline:** follow-on branch `fix/canadabuys-verifier-rights-preflight`, based on PR #119 head `d9cf9c3edc9049a59459e1db0107763cbd15087c`.

This is a repository mapping, not a live Supabase deployment inventory. It does not establish whether manually created production `pg_cron` jobs exist outside the checked-in scheduler definitions. No production cron rows were read or changed as part of this work.

## CanadaBuys

- Edge Function: `supabase/functions/velora-canadabuys-official-reconcile/index.ts`.
- Publisher request: official CanadaBuys Open Tender Notices CSV at `https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv`.
- Existing opportunity updates: `velora_reconcile_canadabuys_records` RPC.
- Separate source-intake authority: `global_discovery_sources` row for organization + `source_code=canada_buys` + exact portal URL, requiring `integration_status=connected` and `is_enabled=true`.
- Independent source-rights authority: exact `sector_source_registry` organization/name/CSV URL row through `velora_assert_source_ingestion_allowed`, requiring enabled, approved rights, public-no-key access, healthy state, and the full required field scope.
- Both checks now run before the CSV request. The current catalog definition in `global-opportunity-discovery-source-reliability-engine.html` labels CanadaBuys `catalog_only`; absent an explicitly authorized connected/enabled intake row, this function intentionally fails closed.

## FreeTender

- No FreeTender-specific Edge Function directory or repository-declared cron job or cron URL was found in the checked-in `supabase/functions` inventory or `backend/supabase/activate-scheduler.sql`.
- The opportunity verifier's source-domain policy explicitly denies automatic checks for source names containing `freetender`; this is a denial rule, not a connector.
- No deployed function name is inferred. If a production cron job exists outside the checked-in scheduler, its `cron.job` row and target URL must be obtained read-only before changing it.

## Nigeria Open Contracting

- Related repository importer: `supabase/functions/velora-kadppa-open-data-import/index.ts`, which reads the Kaduna State KADPPA OC4IDS export. It is a user-authenticated POST endpoint (requires an authenticated bearer token and allowed browser origin), not a scheduled service-role importer.
- The checked-in discovery source catalogue separately lists Nigeria BPP as `catalog_only`; that does not establish a deployed Nigeria-wide Open Contracting connector.
- No KADPPA/Nigeria Open Contracting cron URL appears in `backend/supabase/activate-scheduler.sql`. Do not relabel the Kaduna importer as a nationwide BPP connector or silently convert it to scheduled execution.

## South Africa eTenders

- No South Africa eTenders-specific Edge Function or repository-declared cron URL was found in the checked-in function inventory or `backend/supabase/activate-scheduler.sql`.
- No deployed function name is inferred. Obtain any external production cron row and its exact target URL read-only before proposing a change.

## Checked-in scheduler inventory

`backend/supabase/activate-scheduler.sql` declares the following jobs: TED discovery, World Bank discovery, Grants.gov discovery, Grants.gov detail enrichment, opportunity task generation, USTDA discovery, remote-work discovery, AI task worker, and weekly cron-history cleanup. It contains no FreeTender, Nigeria Open Contracting/KADPPA, or South Africa eTenders job.

## Safety boundary

Do not create, enable, disable, rename, or repoint production schedules from this mapping. The next step for any source not represented here is a read-only export of production `cron.job` rows (job name, schedule, active flag, and command URL) followed by an exact function-name/deployment check. No production writes, imports, or network fetches were performed for this inventory.
