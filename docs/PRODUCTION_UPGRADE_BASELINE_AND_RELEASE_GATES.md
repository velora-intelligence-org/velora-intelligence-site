# Production upgrade baseline and release gates

**Snapshot date:** 2027-01-02  
**Environment:** Supabase production, PostgreSQL 17.12  
**Observed migration ledger head:** `20261225002058`  
**Repository baseline:** `f6c192b84c445634773b7a89f698753033d92058`

This runbook records a read-only production drift assessment. It is not approval to apply migrations, deploy Edge Functions, delete data, provision secrets, or activate workers.

## Observed drift

### Source-run ledger

The production database currently has `public.sector_source_runs`, but the inspected schema does not contain `lease_token` or `heartbeat_at`. The checked production function inventory contains the legacy `record_sector_source_run(...)` function, but not:

- `public.velora_heartbeat_source_run(uuid,uuid)`
- `public.velora_finalize_source_run(...)`
- `public.velora_reconcile_stale_source_runs(integer,integer)`

The production ACL observed for the legacy recorder still includes `authenticated` EXECUTE. Current repository migration `20261229100000_revoke_authenticated_source_run_recorder.sql` revokes that access, and migration `20261231010000_add_source_run_lease_heartbeats.sql` introduces lease/heartbeat/finalization/reconciliation controls. Therefore the production migration ledger is behind those security changes.

Source-run records remain operational telemetry. They are not cryptographic importer attestations, proof of current opportunity availability, provider permission, or applicant-side submission receipts.

### Agent run history

Production `public.agent_runs` has RLS enabled but not forced. Its SELECT policy remains the broad organisation-member policy `agent_runs_select_member`; the creator-scoped policy from the merged repository change is not live.

A read-only row audit observed 25 records with non-empty `task` and 25 with non-NULL `output`. The merged Edge Function/UI minimization change affects new writes and display behavior only; it does not erase historical records.

## Required staged-upgrade procedure

Do not apply the current `main` migration set directly to production. First create a reproducible, isolated PostgreSQL 17 upgrade fixture from the actual production migration baseline and schema state.

1. Obtain a schema-only, access-controlled snapshot of production at the observed baseline. Exclude production row data and all secrets. Record the snapshot checksum and migration ledger.
2. Replay the ordered migrations from the exact recorded baseline to current `main`. Do not assume the repository's legacy SQL files are ordered migrations.
3. Assert that each migration applies once, in order, and that the final schema matches a clean-install fixture.
4. Assert the legacy recorder has no EXECUTE grant to `PUBLIC`, `anon`, `authenticated`, or `service_role` unless a separately reviewed narrow grant is explicitly required.
5. Assert the lease columns and heartbeat/finalizer/reconciliation functions exist with exact signatures and least-privilege ACLs.
6. Test lease ownership, heartbeat, compare-and-set finalization, stale reconciliation, retry behavior, and immutability after reconciliation.
7. Apply the agent creator-scoped RLS migration. Test two distinct users in one organisation, cross-creator SELECT denial, self SELECT, self INSERT, spoofed creator INSERT denial, and non-member denial. Enumerate policies, grants, table ownership, and SECURITY DEFINER functions.
8. Test the Edge Function deployment artifact against the staged schema. Confirm new agent runs persist metadata only and generated output is returned only to the authenticated active caller.
9. Produce a separate historical-data retention proposal for the 25 existing task/output rows. Decide lawful purpose, retention period, backup handling, deletion scope, and recovery before any destructive cleanup. Do not silently rewrite history.
10. Run all repository CI, staging contracts, and independent security review. Record exact migration checksums, function versions, and test run IDs.

## Release gates

A release candidate is blocked until all of the following are evidenced:

- Ordered PostgreSQL 17 upgrade test from the production baseline passes.
- Clean-install and upgrade schemas converge.
- Source-run recorder ACL is verified closed on all API roles.
- Lease/heartbeat/finalizer/reconciliation integration tests pass.
- Agent creator-isolation integration tests pass against the exact upgrade result.
- Historical private-data retention decision is approved and backed up as required.
- Edge Function source and deployed version are reconciled.
- Independent security review approves the complete migration and function change set.
- Rollback/recovery steps are rehearsed without touching production data.

## Explicit non-actions

This assessment did not apply migrations, alter production grants or policies, deploy Edge Functions, modify historical agent-run rows, provision signing keys, change scheduler state, or enable application/email automation.

## Follow-up read-only inventory (2027-01-02)

A subsequent Supabase management inventory succeeded even though direct read-only SQL and advisor-lint queries timed out. This is a metadata-only observation; it does not replace a schema-only dump or prove function bodies/grants.

- Project state: `ACTIVE_HEALTHY`; PostgreSQL `17.12.0.002`.
- Migration ledger: 154 recorded migrations; latest recorded version remains `20261225002058`.
- Public table inventory: `public.sector_source_runs` exists, RLS enabled, 9,703 rows. Its live columns include the run counters/status/timestamps but **do not include** `lease_token` or `heartbeat_at`.
- `public.agent_runs` exists, RLS enabled, 25 rows. Its live columns still include `task` and `output`; this inventory does not inspect or export their values.
- `public.velora_provider_attestations` and `public.velora_provider_attestation_revocations` are absent from the public table inventory.
- The repository tree at the inspected main commit contains 62 SQL files under `supabase/migrations/`. A literal filename-version comparison finds 58 versions not present in the production ledger. This is **not** a safe migration plan: the repository includes restored historical migrations, production has legacy migration history, and the current tree is not a one-to-one representation of all 154 applied records. Do not use this count to select, order, or replay migrations.
- A direct SQL read of `supabase_migrations.schema_migrations` and Supabase advisor lint both timed out. No schema definitions, policies, function bodies, or ACLs were freshly verified by those queries in this follow-up.

### Additional hard blockers

1. The source-run ledger is materially behind current `main`: the 9,703 live rows do not have lease/heartbeat columns, so the merged lease/finalization/reconciliation protections are not live in production.
2. The two provider-attestation tables are absent. Provider permission/identity attestations must not be treated as implemented in production.
3. The agent history privacy and creator-scoped RLS changes remain repository-only until a staged upgrade and deployment are completed.
4. No automatic migration replay, production SQL mutation, Edge Function deployment, secret provisioning, or scheduler change was performed.

### Next evidence required

Obtain a schema-only production export through an approved secure path, reconcile every applied version against migration file checksums and legacy/manual SQL, and build an ordered PostgreSQL 17 upgrade fixture from that exact state. Then independently verify table/function ACLs, RLS policies, function definitions, and Edge Function deployed versions. If the SQL connection remains unavailable, keep the production release blocked rather than infer missing details.

## Follow-up deployed Edge Function inventory (2027-01-02)

The Supabase Edge Function management endpoint returned deployed source bundles for the following active functions. These observations are source-level comparisons against the repository files at the inspected `main` commit; they are not live transaction tests.

| Deployed function | Live version | Observed difference from current repository source | Risk / release treatment |
|---|---:|---|---|
| `velora-agent` | 17 | Live writer persists the generated `output` and task content to `public.agent_runs`; current `main` writer is metadata-only and returns generated output only to the caller. | Private-context minimization is not live. Do not assume the merged privacy fix is deployed. |
| `velora-ted-procurement-import` | 10 | Live source lacks the current `assertScheduledSourceAllowed` preflight and lease heartbeat/finalization calls found in repository `main`. | Source-rights and run-accounting protections are not live in this deployed function. Keep source-run rows telemetry-only and do not activate or rely on this path as attested. |
| `velora-worldbank-procurement-import` | 10 | Same observed gap: live source lacks the current source-rights preflight and lease heartbeat/finalization calls present in repository `main`. | Same fail-closed treatment; deployment requires the staged migration chain and review. |
| `paystack-webhook` | 18 | Live source accepts the modern `Paystack-Signature` header but still contains the direct transaction verification and direct order/fulfilment/revenue write path; repository `main` routes verified processing through `velora_process_paystack_webhook`. | Critical payment trust-boundary drift. Do not deploy/rotate webhook secrets or run live payment tests until the staged database writer, signature overlap, reconciliation, and recovery gates pass. |
| `velora-referral-revenue-engine` | 2 | Live source allows a receipt entry to be marked `verified` based on a supplied payment reference and HTTPS evidence URL, then inserts directly into the revenue ledger. | Critical false-revenue risk. Production verified-receipt totals must not be trusted until the reviewed repository writer is deployed and historical records are reconciled. |
| `velora-opportunity-source-verifier` | 14 | Live source does not contain the current repository's pinned HTTPS transport/destination enforcement. | Critical source-fetch boundary drift. Do not represent the live verifier as protected by the current-main transport controls. |

The live inventory also returned active versions for these functions, but no function was deployed or modified in this audit. The exact deployed source SHA-256 values were recorded by the Supabase endpoint; they should be captured in a release manifest before any controlled deployment. A function version number alone is not evidence that it matches the repository commit.

### Required deployment reconciliation

1. Build a per-function release manifest mapping repository commit, source-file digest, deployed version, deployed source digest, configuration/JWT setting, and migration prerequisites.
2. For each function, review the complete live-to-main diff and confirm required database objects and ACLs exist in the staged PostgreSQL 17 upgrade fixture.
3. Deploy one function at a time only through the approved release process, with a tested rollback artifact and post-deploy read-only verification.
4. For Paystack, first reconcile existing paid orders and receipts, then verify the modern signature path with isolated test credentials and no real payment or fulfilment side effects.
5. For the referral ledger, preserve existing rows and produce a separately reviewed reconciliation report; do not silently reclassify or delete receipts.
6. For agent history, deploy writer and reader together only after creator-scoped RLS is installed and the historical retention decision is approved.
7. For TED/World Bank and the opportunity verifier, deploy only after source-rights and transport integration tests pass against the exact staged schema.

These findings are release blockers, not authorization to deploy. No production function was updated, no secret was changed, and no live payment, importer, or outreach operation was invoked.

## Edge Function release manifest snapshot (2027-01-02)

The following identifiers were retrieved directly from Supabase's deployed-function source endpoint and GitHub's `main` file endpoint. GitHub values are Git blob SHA identifiers; Supabase values are deployed bundle SHA-256 identifiers. They are different representations and must not be compared as if they were the same digest algorithm or byte stream.

| Function | Deployed version | Deployed bundle SHA-256 | Live updated (UTC) | `main` source Git blob SHA |
|---|---:|---|---|---|
| `velora-agent` | 17 | `fba2e07d7e339877f8e2ba062c872584cc8c494fae8769d635b05db1323f7209` | 2026-12-23 16:04:39 | `2b9599c0421d4c44661c9d8cdc8fc1c382913e43` |
| `velora-ted-procurement-import` | 10 | `a2e175689ae58a039ce3dcd4871f6cf8eca218867b47a010425527acda0c9f18` | 2026-12-16 21:47:22 | `f6a624dbc17205ca3d9424c92588815862c17336` |
| `velora-worldbank-procurement-import` | 10 | `de72943567423662d75206cf96bbe184f6ce0c876bb83d5a184354f3263575a0` | 2026-12-18 22:52:11 | `3e3d1e5088ebd55cbebf184d45de29b9a444fd8c` |
| `paystack-webhook` | 18 | `99b0a24a1d26a9a4164bca5a89f64c0f1e7e88b0ea483a3387481c850642ce1f` | 2026-12-18 03:12:37 | `da073fd072925172958043403451a4e0a04d4c8f` |
| `velora-referral-revenue-engine` | 2 | `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b` | 2026-12-19 00:27:08 | `c9a5f43d0965763aef6589bf408f0fedd209dac0` |
| `velora-opportunity-source-verifier` | 14 | `d56c24d266569b6ab2dbe8d0cfe995bc72eea2668d6950588a547f608d4de0cc` | 2026-12-17 13:35:14 | `9e6c499ccfb8721ab212ccffd1ee2bfb89e87be9` |

All six deployed functions were reported `ACTIVE` with JWT verification enabled for the two importer/agent/verifier functions and disabled for the two webhook/revenue functions as configured in Supabase. These metadata values are a dated observation, not a deployment instruction. The live-to-main source differences above remain release blockers.

### Exact release identity required before deployment

A release candidate must record the exact repository commit and source tree, deterministic build inputs, per-function source file list, deployed bundle SHA-256 after deployment, function version, JWT setting, secrets/configuration *names and versions only* (never values), required migration versions, and rollback artifact. A reviewer must compare the deployed bundle to the release candidate's reproducible bundle. Git blob SHA values alone are not proof of the final deployed bundle contents.

### Merge commit site checks

For merge commit `10e5b8a145f29d2f0704af247d674bcb80e7cc0c`, GitHub Pages deployment and website health check completed successfully. The source-validation workflow and several component tests were still in progress at the last observed check snapshot; do not infer their eventual result from the completed website checks.


## Production Edge Function telemetry follow-up — 2027-01-02

Read-only log window: **2027-01-01 10:30:00Z through 2027-01-02 10:30:00Z**. Source: Supabase unified `function_edge_logs` and `function_logs` for project `gecptrxvdjwdtlktmmry`. No function, database, scheduler, or secret was changed.

### Runtime compatibility evidence

Boot events for three deployed functions reported:

`supabase-edge-runtime-1.82.0-patch.1 (compatible with Deno v2.1.4)`

This is the first observed production runtime compatibility string for this project and is why PR #349 pins CI Deno to v2.1.4. The CI pin does not by itself reproduce the Supabase Edge Runtime wrapper; a disposable runtime-container test pinned to the same Edge Runtime patch remains a separate release gate.

### HTTP status observations

The 24-hour request aggregation recorded the following non-2xx outcomes:

| Function | Status | Requests |
|---|---:|---:|
| `velora-sector-opportunity-source-verifier` | 500 | 41 |
| `velora-task-worker` | 500 | 31 |
| `velora-grantsgov-detail-enrichment` | 502 | 32 |
| `velora-scheduled-worldbank-discovery` | 409 | 15 |
| `velora-scheduled-remote-work-discovery` | 502 | 3 |
| `velora-email-reply-monitor` | 500 | 3 |
| `velora-task-worker` | 503 | 3 |

These requests used `pg_net/0.20.4` as the user agent in the sampled failure records. Several 500 responses ran for tens of seconds; sampled execution times included approximately 31–136 seconds. The gateway reported generic `EDGE_FUNCTION_ERROR` for the sampled 500/502/503 responses.

### Interpretation and required follow-up

- The logs prove that non-2xx scheduled invocations occurred; they do **not** establish the underlying application exception or whether any specific 409 was an expected lease/concurrency conflict.
- For the sampled task-worker, sector-verifier, and Grants.gov enrichment executions, `function_logs` showed boot/shutdown without an application error message; their root causes remain **unresolved**. A separate remote-work discovery execution did emit a structured SQL statement-timeout error, documented below. Do not generalize that timeout to the other functions.
- Preserve the current fail-closed production posture. Do not activate, disable, redeploy, or retry workers based solely on these HTTP summaries.
- Next investigation: correlate each request with scheduler/pg_net invocation records and database-side run/job state; add bounded structured error telemetry that excludes credentials, lease tokens, and applicant data; then reproduce each failure against disposable PostgreSQL 17 and the pinned Edge Runtime before proposing a production fix.
- Reconcile any claimed task completion against persisted job state and immutable artifacts; an HTTP 500 alone does not prove a task was lost or duplicated.



## Remote-work scheduled discovery: correlated SQL timeout and deployed drift — 2027-01-02

Read-only investigation of the 2027-01-01 10:30Z–2027-01-02 10:30Z window correlated one failing invocation of `velora-scheduled-remote-work-discovery` with its Edge Function console output:

- HTTP response: `502` at `2027-01-02T07:08:51.116Z`.
- Execution ID: `04bbd892-3157-48fe-a87a-7c935f7973f0`.
- Function log: `Velora remote-work scheduled discovery failed: canceling statement due to statement timeout | 57014`.
- PostgreSQL logs contain repeated `canceling statement due to statement timeout` events with SQLSTATE `57014` across the same window, including multiple events around the scheduled invocation times.

This proves that at least one remote-work discovery failure was caused by a database statement timeout. It does not identify which exact SQL statement timed out; the available Postgres error rows did not include query text or process identifiers. Do not infer a single slow query or change global statement timeouts without query-level evidence.

### Deployed function drift

Read-only function retrieval reported deployed `velora-scheduled-remote-work-discovery` version **24**, deployed bundle SHA-256:

`389cbc2656e9c39a48bbd376588690cbede8dfb8213e09c3df3fcb3eb604cfa4`

Current repository `main` source is `supabase/functions/velora-scheduled-remote-work-discovery/index.ts`, Git blob SHA:

`056c54c5946382f0805c5c8fa24bf7c483c99fdd`

The hashes are different representations and must not be compared directly. Source inspection found the deployed v24 bundle does not contain the current main implementation's:
- source-rights preflight before importer execution;
- lease token and heartbeat protection;
- compare-and-set source-run finalization;
- bounded one-source feed path and corresponding current evidence semantics.

The deployed function instead has a legacy multi-feed path and direct source-run updates. This is a material production drift and trust-boundary gap. It is **not** authorization to deploy the main version: the live `sector_source_runs` schema was separately confirmed to lack `lease_token` and `heartbeat_at`, which the current implementation requires.

### Other sampled HTTP failures

For selected `velora-task-worker` (500), `velora-sector-opportunity-source-verifier` (500), and `velora-grantsgov-detail-enrichment` (502) executions, their correlated function console logs contained boot/shutdown records but no application error message. Their causes remain unresolved; do not attribute the remote-work SQL timeout to these functions.

### Required safe follow-up

1. Correlate each remote-work run ID with its exact SQL operations using staging instrumentation or query-level diagnostics that do not expose applicant data, secrets, or lease tokens.
2. Reproduce the legacy and current query patterns against a disposable PostgreSQL 17 database with representative row counts, indexes, and statement-timeout settings.
3. Build a staged migration/deployment plan for the missing lease columns and source-run invariants, including backup/restore and rollback evidence, before any production deployment.
4. Do not raise database statement timeouts, activate/deactivate schedules, retry jobs, deploy functions, or apply migrations as an unreviewed response to these logs.

No production function, migration, schedule, secret, or database row was changed during this investigation.


### PostgreSQL statement-timeout query signatures

A second read-only aggregation of the same 24-hour log window found **275** PostgreSQL events with SQLSTATE `57014`; **272** included a parsed query signature. Grouping by query ID and database role, with string literals redacted, showed these highest-frequency signatures:

| Timeout events | Database role | Redacted statement shape |
|---:|---|---|
| 42 | `authenticator` | PostgREST SELECT on `sector_opportunities` filtering organization, `source_verified`, status, non-null source URL, and excluded URLs; returns listing fields and deadline ordering. |
| 34 | `authenticator` | PostgREST call to `velora_worker_claim_jobs` with organization, worker, limit, and lease duration. |
| 32 | `supabase_admin` | Read from `extensions.pg_stat_statements` joined to `pg_database`. |
| 24 | `authenticator` | PostgREST SELECT on `sector_opportunities` filtered by source name, non-null source record ID, and `evidence_excerpt ILIKE`. |
| 14 | `authenticator` | PostgREST SELECT on `sector_opportunities` filtered by organization and `source_verified`, including a total-count query. |
| 14 | `authenticator` | INSERT into `sector_source_runs` via PostgREST. |
| 13 | `postgres` | `SELECT public.velora_refresh_canadabuys_triage_tasks()`. |
| 11 | `authenticator` | UPDATE of `sector_source_runs` via PostgREST. |

The log aggregation is by normalized query identity, not by Edge Function execution. Some statements are shared across workers and clients; the counts cannot be assigned to a particular scheduled function without request/session correlation. The `supabase_admin` rows also include diagnostic/observability queries and should not be confused with product workload.

### Performance investigation priorities

1. Inspect EXPLAIN plans and index coverage in a disposable PG17 copy for the `sector_opportunities` filtering/count signatures, with representative row counts and RLS enabled.
2. Reproduce `velora_worker_claim_jobs` under realistic concurrent claim load; measure lock waits, scan rows, and lease-update contention.
3. Separate application workload from observability/diagnostic SQL when analyzing the `pg_stat_statements` and database-size probes.
4. Review `sector_source_runs` insert/update patterns and CanadaBuys triage refresh separately; do not infer that all 57014 events share one cause.
5. Do not add speculative indexes, raise global timeouts, or rewrite live functions until plans, lock evidence, and rollback-safe staging tests support a specific change.


### Read-only production table/index context

A read-only catalog/statistics snapshot taken during the investigation reported:

| Table | Estimated rows | Total size | Seq scans | Index scans | Estimated dead tuples | Last auto-analyze |
|---|---:|---:|---:|---:|---:|---|
| `sector_opportunities` | 68,097 | 313 MB | 8,280 | 5,969,897 | 12,522 | 2026-12-31 03:31Z |
| `automation_jobs` | 6,327 | 47 MB | 2,288 | 22,907,017 | 462 | 2027-01-02 05:40Z |
| `sector_source_runs` | 9,444 | 9.6 MB | 331 | 11,761 | 1,434 | 2027-01-01 20:34Z |

These are PostgreSQL estimates/cumulative statistics, not exact live row counts or proof that a particular query used a sequential scan. The `sector_opportunities` index inventory includes:
- `sector_opportunities_source_verification_probe_idx` on `(organization_id, source_verified, source_url)` including `id`;
- `sector_opportunities_unverified_handoff_queue_idx` on `(organization_id, deadline_at, created_at)`, partial to unverified rows with a source URL and eligible workflow statuses;
- no listed trigram/GIN index on `evidence_excerpt`, despite a recurring query signature using `evidence_excerpt ILIKE`.

This inventory suggests concrete plan-review targets but does not justify adding indexes yet. In particular, the existing partial handoff index may already support the `source_verified=false` branch; the actual bound parameter values and EXPLAIN plans are needed before proposing an index or query rewrite. Validate plans in a disposable PG17 clone with RLS and representative data, and measure write amplification/storage cost as well as read latency.


## Opportunity verification query: read-only EXPLAIN evidence — 2027-01-02

A read-only `EXPLAIN (FORMAT JSON)` was obtained for a representative production opportunity-verification query scoped to the Velora organization, unverified rows, active/new workflow statuses, non-empty source URLs, and deadline/publication ordering.

The planner selected `sector_opportunities_source_provider_idx` with:
- Index condition: `organization_id = <Velora organization UUID>`.
- Residual filters: `source_verified = false`, `status = ANY ('{new,active}')`, and non-empty trimmed `source_url`.
- A separate sort on `deadline_at ASC NULLS LAST, published_at DESC NULLS LAST, created_at DESC`.
- Estimated plan rows: 1; estimated total cost: 1.91.

This is a planner estimate from a representative query, not an execution measurement. It does not establish actual rows scanned, buffer reads, runtime, RLS overhead, or whether the original timed-out query had identical predicates/parameters. A subsequent separate EXPLAIN request for the evidence-excerpt `ILIKE` signature failed at connection timeout; no plan was obtained for that query.

### Next performance experiment

Use a disposable PostgreSQL 17 clone with representative production-scale data and RLS enabled to compare:
1. Existing plan and index behavior with realistic parameter distributions.
2. A candidate composite/partial index that aligns organization, source-verification state and workflow status while preserving deadline ordering.
3. Evidence-text search with and without a suitable trigram index, measuring index build/write overhead and query latency.
4. Worker claim RPC behavior under concurrent claims, measuring lock waits and rows examined.

Capture `EXPLAIN (ANALYZE, BUFFERS, WAL, SETTINGS)` only on the disposable clone, not on production. Keep any index proposal as a separately reviewed migration with rollback and storage/write-amplification evidence. No production index, schema, timeout, function, or scheduler change is authorized by this diagnostic.

A separate second EXPLAIN request failed due to connection timeout. This is recorded as an unavailable diagnostic result, not as evidence of a query-level timeout.


## Confirmed production migration and RPC gap — 2027-01-02

A fresh Supabase Management API migration inventory succeeded. It returned 154 recorded migrations, with the newest applied version still `20261225002058`. The project reports `ACTIVE_HEALTHY` on PostgreSQL `17.12.0.002`. This is a successful migration-ledger read, not an inference from a timeout.

A successful read-only `pg_proc` query scoped to `public` returned zero rows for all five current-main RPC dependencies:

- `velora_heartbeat_source_run`
- `velora_finalize_source_run`
- `velora_list_verified_revenue_receipts`
- `velora_record_manual_revenue`
- `velora_process_paystack_webhook`

The repository contains these later migration files, none of whose versions appears in the production ledger returned by the inventory:

| Migration version | File | Dependency / purpose |
|---|---|---|
| `20261227233000` | `restrict_source_run_recorder` | Restricts source-run recorder access. |
| `20261229100000` | `revoke_authenticated_source_run_recorder` | Removes authenticated execution from the legacy recorder. |
| `20261229210000` | `manual_revenue_owner_rpc` | Creates the narrow manual-revenue executor role and owner-scoped RPCs. |
| `20261229220000` | `verified_receipt_read_completeness` | Restricts collected-revenue reads to provider-verified receipts. |
| `20261230210000` | `reconcile_stale_source_runs` | Adds bounded stale-run reconciliation. |
| `20261230230000` | `prevent_reconciled_source_run_overwrite` | Makes reconciled source runs terminal. |
| `20261231010000` | `add_source_run_lease_heartbeats` | Adds lease columns and source-run heartbeat/finalizer RPCs. |
| `20270101023510` | `verified_paystack_receipt_read` | Tightens verified Paystack receipt read criteria. |
| `20270101030000` | `paystack_database_verified_webhook` | Adds the isolated database Paystack signature verifier and protected payment transition. |

The list above is a bounded set of directly relevant, currently absent migration versions; it is not the complete set of post-baseline repository migrations. Do not replay these files individually or out of order. The exact ordered chain, dependencies, roles, grants, and any later corrective migrations must be reviewed as a whole.

### Paystack migration precondition check

The `20270101030000_paystack_database_verified_webhook.sql` migration deliberately aborts if legacy verified receipt rows or paid store orders exist. A successful read-only production aggregate returned:

- `store_orders` with `status='paid'`: **0**
- `global_revenue_ledger` receipt rows with `status='verified'`: **0**

This means the migration's two explicit legacy-state guards would not currently reject the observed data snapshot. It is not a complete migration-readiness verdict: other schema, role, Vault, trigger, extension, grant, lock, backup, and rollback preconditions remain to be tested. Recheck these counts immediately before any future approved staging/production window; do not treat this observation as authorization to apply the migration.

### Current disposition

1. The five required public RPC names are absent in production; the main entrypoints depending on them remain non-deployable.
2. The source-run lease migration and security restrictions are not applied; do not activate or deploy importers that require them.
3. The narrow manual-revenue role and receipt-read controls are not present; keep production revenue reporting conservative and do not trust caller-submitted receipt evidence.
4. The Paystack database verifier migration is absent. Keep the currently deployed payment path unchanged until an isolated migration rehearsal, exact signature tests, security review, and rollback/replay plan pass.
5. No production writes, migrations, Edge Function deployments, secret changes, or schedule changes were performed during this follow-up.

### Required next engineering work

Build a disposable PostgreSQL 17 upgrade fixture from the exact production baseline, apply the full ordered migration chain in the fixture, and run the repository's SQL trust-boundary tests. Include the Paystack guard with explicit tests for zero and non-zero legacy states. Verify all five RPC signatures, owners, grants, `SECURITY DEFINER` settings, trigger behavior, and role memberships. Only after successful independent review should a separate production change proposal be prepared; production remains unchanged without explicit authorization.
