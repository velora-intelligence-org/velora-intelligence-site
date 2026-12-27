# Production source-path and scheduler mapping

**Code baseline:** this follow-on branch is based on PR #119's exact head, `d9cf9c3edc9049a59459e1db0107763cbd15087c`.

**Production evidence:** read-only Supabase Edge Function inventory and `cron.job` inspection on 2026-12-27. No cron rows, function deployments, schedules, or production data were changed.

## Five uncovered scheduled paths

| Production cron job | Schedule (UTC) | Active | Exact deployed Edge Function | Deployed version | Repository status on this branch |
|---|---:|---:|---|---:|---|
| `velora-canadabuys-csv-import-daily` (job 35) | `0 14 * * *` | yes | `velora-canadabuys-csv-connector` | 5 | Restored under `supabase/functions/velora-canadabuys-csv-connector/`; dual source-intake and source-registry gates added |
| `velora-freetender-discovery-30m` (job 12) | `*/30 * * * *` | yes | `velora-scheduled-freetender-discovery` | 6 | Restored under `supabase/functions/velora-scheduled-freetender-discovery/`; source-registry gate added |
| `velora-nigeria-open-contracting-30m` (job 13) | `7,37 * * * *` | yes | `velora-nigeria-open-contracting-discovery` | 12 | Restored under `supabase/functions/velora-nigeria-open-contracting-discovery/`; per-source registry gates added for Taraba OCDS and Kaduna KADPPA |
| `velora-south-africa-etenders-daily` (job 36) | `0 20 * * *` | yes | `velora-south-africa-etenders-discovery` | 2 | Restored under `supabase/functions/velora-south-africa-etenders-discovery/`; source-registry gate added |
| `velora-sector-opportunity-source-verifier-15m` (job 14) | `2-59/5 * * * *` | yes | `velora-sector-opportunity-source-verifier` | 22 | Existing repository function; exact canonical source-registry URL and rights gate added before each notice fetch |

The verifier job name says `15m`, but its actual cron expression runs every five minutes after minute 2. The expression, not the label, is authoritative.

## CanadaBuys secondary schedule

- `velora-canadabuys-official-reconcile-daily` (job 33), schedule `30 14 * * *`, is **inactive** and targets `velora-canadabuys-official-reconcile` (deployed version 2).
- `velora-canadabuys-triage-refresh-15m` (job 34), schedule `10-59/15 * * * *`, is active but calls the SQL function `public.velora_refresh_canadabuys_triage_tasks()`, not an Edge Function.
- Both CanadaBuys Edge Functions are now guarded in the repository. The active daily CSV connector must pass both the independent `velora_global_source_intake` authorization and the exact `sector_source_registry` gate before downloading the CSV. The inactive reconciliation handler uses the same two checks.

The production intake row for source ID `74766e20-30b4-48e5-9360-f59a970c10c3` was read-only inspected. It currently reports `access_mode=public_feed`, `rights_status=permitted`, `auth_required=false`, `automation_allowed=true`, permitted actions including `ingest` and `read_public_records`, and both intake status fields `connected`. The new helper requires all of these conditions and exact organization, ID, name and URL matching. It never changes intake state. **Review discrepancy:** the same row's free-text `review_notes` still says the direct CSV adapter is not yet implemented or tested, despite a non-null `adapter_tested_at`, HTTP 200, and a configured `canadabuys_csv_v1` parser. Treat that note as stale-or-unresolved evidence requiring reviewer reconciliation; the structured connected state alone must not be used to waive the independent source-registry gate.

## Separate adjacent scheduled engine

- `velora-global-source-connector-engine-15m` (job 29), schedule `*/15 * * * *`, is active and targets deployed `velora-global-source-connector-engine` version 5.
- This adjacent generic source-intake engine was also restored into the repository and gated on the exact source-registry row before RSS/JSON publisher requests. It now requires both `ingest` and `read_public_records` permissions and no longer changes intake `status` or `connector_state` after an adapter test. It records operational telemetry only; the source remains in its existing authorization state pending a separately approved control-plane transition.

## Rights and activation protections in this follow-on

- Scheduled importers must call the shared, read-only `velora_assert_source_ingestion_allowed` gate before publisher requests.
- The gate requires the exact source registry row, approved rights, enabled state, public-no-key access, healthy state, and every requested field in `permitted_fields`.
- The CanadaBuys connector and reconciliation handler additionally require the separate source-intake row to remain explicitly connected, permitted, automation-enabled, unauthenticated, and permitted for both ingestion and public-record reads.
- The restored FreeTender, Nigeria, South Africa and generic RSS/JSON importers no longer create, enable, disable, or mark source-registry rows healthy/degraded. They record run outcomes only.
- The CanadaBuys CSV importer no longer changes source-intake `status`, `connector_state`, or `adapter_config`. The generic source-intake engine also no longer changes `status` or `connector_state`. It may update operational timestamps and run telemetry after a successful import; it cannot grant rights or activate the source.
- The opportunity verifier records a rights-denial outcome and does not fetch when the exact registry row is missing, ambiguous, or unapproved.

No production cron job has been disabled or repointed. No Edge Function has been deployed. The 86-row source-registry reset impact and PR #119's independent security/operational review remain separate release gates.


## CI trigger verification

The prerequisite branch `fix/scheduled-source-rights-preflight` now includes `fix/canadabuys-verifier-rights-preflight` in the `site-validation.yml` pull-request branch filter. This ensures GitHub can run the source-validation workflow for this follow-on PR when its head is updated. The workflow result must still be checked against the resulting exact head SHA; this documentation is not evidence that CI has passed.
