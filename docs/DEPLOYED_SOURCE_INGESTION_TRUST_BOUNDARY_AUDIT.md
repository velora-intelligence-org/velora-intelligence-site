# Deployed Source Ingestion and Verification Path Audit

**Audit date:** 2026-12-26  
**Supabase project:** `gecptrxvdjwdtlktmmry`  
**Scope:** Read-only inspection of currently deployed Edge Function metadata and function source. No database writes, function deployments, migrations, or source fetches were performed.

## Executive finding

The deployed project has several active source importers and a separate source-registry health-check function. The importer paths write operational run telemetry and, in several cases, update `sector_source_registry.health_status` and `last_success_at` directly. The health-check function probes source URLs and updates health status. These are useful operational signals, but neither path is sufficient evidence for the stronger `live_verified` lifecycle state.

The deployed `velora-global-source-connector-engine` is a separate intake/connector pipeline using `velora_global_source_intake` and `velora_source_connector_runs`; it is not currently the same ledger as `sector_source_registry` / `sector_source_runs`.

## Deployed function inventory inspected

The following were returned as ACTIVE by the Supabase Edge Function listing on the audit date:

| Function | Deployed version | JWT verification | Observed role in the source path |
|---|---:|---|---|
| `velora-scheduled-ted-discovery` | 14 | false | Fetches TED API; checks registry enabled/rights/health; records a source run; updates registry health and success timestamps. |
| `velora-scheduled-worldbank-discovery` | 17 | false | Fetches World Bank API; checks registry enabled/rights/health; records source-run telemetry. |
| `velora-scheduled-remote-work-discovery` | 24 | false | Fetches Remote OK, Jobicy and Himalayas feeds; records one aggregate source run; checks per-source registry state and freshness. |
| `velora-scheduled-grantsgov-discovery` | 9 | false | Fetches Grants.gov API; creates/updates registry and source-run records; writes healthy/degraded status. |
| `velora-scheduled-ustda-discovery` | 8 | false | Fetches USTDA feed; writes registry status and source-run telemetry. |
| `velora-nocopo-ocds-import` | 7 | true | Imports OCDS data; writes registry and source-run telemetry. |
| `velora-source-registry-health-check` | 8 | false | Probes registered URLs and updates health status; this is a health probe, not a content-ingestion proof. |
| `velora-global-source-connector-engine` | 5 | false | Uses scheduler-secret authentication and `ctx.supabaseAdmin`; processes approved rows from `velora_global_source_intake`, runs configured adapters, updates connector state and writes `velora_source_connector_runs`. |

**Important:** JWT-verification metadata is not proof of who invoked a function or which database role a particular query used. The code paths must be inspected for their actual authentication wrapper and client construction before assigning a trusted-writer identity. No conclusion that every listed importer uses a service-role client is made by this inventory.

## Trust-boundary observations

1. **Importer success is not opportunity verification.** A successful HTTP response, parsed feed, or inserted row proves at most that the importer completed its defined operation. It does not prove the listing is open, eligible, accurate, complete, or suitable for an application.
2. **Registry health is not lifecycle verification.** Direct writes to `health_status`, `last_checked_at`, or `last_success_at` are mutable operational state. They must not independently authorize `live_verified`.
3. **Health probes have a narrower purpose.** The registry health checker probes URLs and writes health results. A reachable URL or acceptable HTTP response does not prove that the expected dataset was parsed or that usable records were persisted.
4. **Source-run rows are telemetry.** The existing run records are useful for observability and reconciliation, but any client-writable recorder or mutable run row must not be treated as an immutable attestation of the underlying fetch.
5. **The global connector engine is a distinct system.** Its current run evidence is stored in `velora_source_connector_runs`, with metadata explicitly recording that eligibility and current-status verification are false. Do not silently treat these rows as evidence in the sector-source lifecycle.
6. **Scheduled function endpoints have mixed auth configuration.** Several importers have `verify_jwt=false`. Confirm the function's internal scheduler-secret/authentication wrapper and gateway configuration before treating its writes as a trusted server-side attestation. The connector engine source explicitly uses `withSupabase({auth:"secret:velora_scheduler"}, ...)`; do not generalize that implementation to other functions without checking their source.

## Recommended evidence architecture

- Keep the evidence ledger private and append-only; do not expose it through the public Data API.
- Bind every evidence row to the exact organization, source registry row, canonical official endpoint, importer/function identity, adapter version, fetch start/end, observed HTTP result, parser/schema validation, counts, digest/manifest, outcome and correlation/idempotency key.
- Generate evidence only inside the server-side importer after the fetch, parser checks and persistence operation have completed. Do not accept evidence claims from a browser or arbitrary authenticated client.
- Separate `health_probe`, `content_fetch`, `parser_validation`, `record_persistence` and `opportunity_status_check` evidence types.
- A lifecycle guard must require fresh, successful, matching content-fetch + parser-validation + persistence evidence from an approved trusted writer. It must verify organization/source/endpoint/adapter binding and freshness policy; historical success, registry health, cron invocation or caller-supplied counts are insufficient.
- Keep listing-level source verification, open/closed status, eligibility, deadline validity and application-route verification as separate states. Source-feed ingestion must not set those claims to verified.
- Before implementing a common writer, map all importer call sites and decide whether the ledger should be emitted by each importer or through a narrowly scoped internal RPC. Do not use `current_user` inside a SECURITY DEFINER function as proof of the original caller.
- Review every function's scheduler authentication, Supabase client construction, secrets, role grants and failure handling. Do not change `verify_jwt` or deploy any function as part of this audit.

## Required follow-up before implementation

1. Inspect the full source of each importer, including shared wrappers and imports, to establish the actual caller authentication and database client role.
2. Identify all writes to `sector_source_registry` and `sector_source_runs` across deployed functions and browser clients.
3. Establish canonical source identity. Existing source-run history has used source names for some importers; prefer immutable registry IDs and exact endpoint binding for new evidence.
4. Define adapter version and freshness SLA for each source family.
5. Build SQL tests for forged evidence, stale evidence, mismatched organization/source/endpoint/adapter, append-only enforcement, idempotency, and workspace isolation.
6. Test the writer from the real importer execution path in staging before enabling any lifecycle transition.
7. Review the separate `TRUNCATE` grants identified in the earlier compatibility audit; RLS does not constrain TRUNCATE. Treat grant remediation as a separately reviewed change.

## Explicit non-actions and limitations

- No production database changes or data updates.
- No migrations applied and no SQL/RLS test suite executed.
- No Edge Function source deployed or modified.
- No live source requests or fresh source data collected.
- No proof that every active Edge Function is healthy merely because its deployment status is ACTIVE.
- This document is an implementation audit, not an assertion that any source is now `live_verified`.
