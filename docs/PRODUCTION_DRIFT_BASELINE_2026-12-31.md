# Velora production drift baseline — 2026-12-31

**Snapshot time:** 2026-12-31 20:16 UTC+01:00  
**Project:** `gecptrxvdjwdtlktmmry` (`eu-west-1`, PostgreSQL 17)  
**Repository baseline:** `main` at `2674f4b07e1d86e12d81640abbb7b2a2d59040f9`  
**Method:** read-only Supabase project, Edge Function, migration-ledger and SQL aggregate inspection. No production writes, migrations, function deployments, secret changes or scheduler changes were made.

## Release-blocking drift

### Edge Functions

| Inventory | Count |
|---|---:|
| Function directories in current repository (excluding `_shared`) | 53 |
| Functions deployed in Supabase | 72 |
| Repository-only functions | 3 |
| Deployed-only functions with no matching source directory | 22 |

Repository-only functions:
- `commerce-connection-callback`
- `velora-business-outreach-enqueue`
- `velora-email-reconciliation-review`

Deployed-only functions:
- `commerce-operations`
- `paystack-verify-`
- `scheduled-opportunity-discovery`
- `velora-agent-`
- `velora-canadabuys-csv-connector`
- `velora-capture-portal-questions`
- `velora-global-source-connector-engine`
- `velora-grantsgov-eligibility-retry`
- `velora-grantsgov-status-reconciler`
- `velora-nigeria-open-contracting-discovery`
- `velora-nocopo-ocds-import`
- `velora-platform-connection`
- `velora-portal-handoff`
- `velora-proposal-generator`
- `velora-referral-revenue-engine`
- `velora-route-finder`
- `velora-scheduled-freetender-discovery`
- `velora-shopify-sync`
- `velora-source-shape-inspector`
- `velora-south-africa-etenders-discovery`
- `velora-taraba-ocds-import`
- `velora-uk-procurement-discovery`

**Required action:** retrieve and preserve the deployed source for every deployed-only function, compare it with current behavior and security policy, and reconstruct maintainable source before replacing or deleting any deployed function. Do not bulk-deploy repository functions or delete deployed-only functions based on names alone.

### Database migrations

| Inventory | Count |
|---|---:|
| Migration versions in live Supabase ledger | 154 |
| SQL migration files in current repository | 41 |
| Repository migration files absent from live ledger | 38 |
| Repository migration versions matched in live ledger | 3 |
| Live ledger versions without a same-version file in current repository | 151 |

The live ledger's latest version is `20261225002058`. The repository contains migration files through `20261231010000`.

The 38 repository migration versions not present in the live ledger are:

```text
20261217133000
20261218061000
20261218180000
20261218190000
20261218193000
20261218210000
20261220150000
20261220160000
20261220170000
20261220180000
20261220231500
20261221005900
20261221010000
20261222120000
20261222130000
20261223142000
20261223143500
20261223150000
20261223152000
20261223170000
20261223201500
20261224124000
20261224180000
20261224235000
20261226180000
20261226190000
20261226193000
20261226200000
20261226210000
20261226220000
20261226230000
20261227233000
20261227234500
20261228200000
20261229180000
20261230210000
20261230230000
20261231010000
```

**Required action:** reconstruct a canonical migration history and map each live schema object/policy/function to its originating migration. Validate every unapplied migration against the live catalog and dependencies. The 151 ledger-only versions must be identified from the actual historical migration artifacts or reconstructed from schema history. Never replay the repository folder wholesale or infer that a missing ledger version means the SQL was never applied.

## Live workflow snapshot

### Application preparation and queue

- `application_preparation_jobs`: 2,107 queued; all 2,107 have `available_at` set to 2099-12-31.
- 252 preparation jobs are ready.
- `job_applications`: 2,997 rows in `Queued`; all are older than seven days in the snapshot; 275 are `Ready for review`.
- The `velora-application-preparer-5m` cron job is inactive.
- The `velora-email-auto-sender-5m` cron job is inactive.
- The `velora-requeue-verified-application-preparation-5m` cron job is active.
- The `velora-sector-opportunity-source-verifier-15m` cron job is active.
- In the preceding 24-hour `cron.job_run_details` snapshot, the requeue job had 207 successful runs and 81 failures; the sector verifier had 218 successful runs and 70 failures. Both failure groups reported `job startup timeout`; each job also had a successful run after the recorded failures.
- A separate Supabase log query for 2026-12-30 14:00 UTC through 2026-12-31 14:00 UTC found 163 HTTP requests to verifier v22: 137 responses were 200 and 26 were 500. Mean request duration was about 25.4 seconds for 200 responses and 45.2 seconds for 500 responses; the slowest 500 response took about 97.8 seconds. The corresponding function log stream recorded 175 boot events and 175 shutdown events (173 with reason `EarlyDrop`, 2 with reason `WallClockTime`). These aggregate events are not proven to pair one-to-one with the HTTP response groups, and the log query did not expose the underlying exception; do not infer a root cause from these counts alone.
- Source review of `supabase/functions/velora-sector-opportunity-source-verifier/index.ts` identified a concrete runtime-pressure mechanism: the handler selects up to 10 stale opportunities, enforces `concurrency = 1`, and each selected record performs multiple Supabase operations plus an external publisher fetch with a 12-second timeout before finalization. This can accumulate long sequential request times. It is a credible contributor to long runs, but it does not explain the individual HTTP 500 responses or prove the cause of cron `job startup timeout`; those still need request-level error capture. The handler's `limit` parameter is capped at 10 and defaults to 10 when the scheduler sends no limit.
- Read-only inspection of `net._http_response` recovered concrete failure bodies: the verifier's 500 response returned `canceling statement due to statement timeout`; a concurrent `velora-task-worker` 500 returned `Could not claim jobs` with the same PostgreSQL statement-timeout detail. The verifier's exact selection query was inspected with `EXPLAIN` and planned a `Parallel Seq Scan` over `sector_opportunities` followed by a sort; its existing indexes do not match the complete organization/status/deadline/created ordering predicate. The task worker's claim candidate query also planned a `Seq Scan` over `automation_jobs` followed by a sort and row locking. These are strong index/query-plan remediation targets; no index or production SQL was changed during this audit.
- The live cron definition for `velora-sector-opportunity-source-verifier-15m` is actually `2-59/5 * * * *` (every five minutes), and it sends `{"limit":10}` with a 120,000 ms HTTP timeout. The job name therefore understates its actual frequency. The requeue job also runs every five minutes. The last 24-hour cron aggregation still showed 207 successful / 81 failed requeue runs and 218 successful / 70 failed verifier runs; the most recent inspected runs were succeeding. Do not conflate the cron extension's `job startup timeout` rows with the separate HTTP handler statement-timeout failures.
- The exact source-verifier query plan is a parallel sequential scan plus sort across an estimated 34,028 qualifying rows before applying the 250-row page limit. `source_verified IN (false,true)` does not narrow the scan, and existing indexes do not satisfy its full predicate/order. The task worker claim plan also sequentially scans `automation_jobs` (estimated 743 candidate rows), sorts by priority/creation time, then locks rows; existing claim indexes omit the organization-first access pattern used by this overload. These explainable plan gaps are candidates for separately tested indexes/query rewrites, not authorization to apply DDL to production.
- Current application-preparation queue recheck: 2,107 queued jobs are deferred to 2099, zero are due now, and 252 are ready. Re-evaluating the exact owner/application/source/CV/fresh-open predicate used by the claim RPC returned **zero eligible application rows and zero matching queued preparation jobs**. The 2099 deferral is therefore currently protective; simply moving `available_at` forward or enabling the preparer would not create valid work and could violate the seven-day verified-open gate.
- No production application preparation or external email sending was enabled by this audit.

### Opportunity verification

- 932 rows are `verified_open`.
- 79 rows are `verified_not_open`.
- 67,699 rows are `unverified`.
- 4,257 rows are source-verified but still have an unverified current-status state.
- All 932 `verified_open` rows have a check timestamp and none is older than 30 days.
- The latest recorded current-status check is 2026-12-25 00:12:54 UTC.
- The active sector source verifier is deployed at v22 and its code updates `source_verified`; it does not update `current_status_verification` or `current_status_checked_at`.
- The deployed-only Grants.gov status reconciler v6 updates those current-status fields for its own queue; no matching cron job was found in the inspected `cron.job` entries.

The `verified_open` count is not equivalent to full global opportunity readiness. The much larger unverified population remains a material coverage and verification backlog.

### Payments and collected revenue

- 10 store orders are pending in the snapshot; no paid orders were returned.
- `global_revenue_ledger` contains zero receipt rows and zero verified receipt rows.
- No collected revenue was evidenced by this audit.
- Deployed `velora-referral-revenue-engine` v2 accepts a user-entered payment reference and HTTPS evidence URL and writes a receipt with `status='verified'`. This is not independent payment verification.
- PR #268 contains a current-main source fix that blocks manual receipts and restricts receipt reporting to matching Paystack-backed order evidence. It is not merged or deployed as of this snapshot.
- Deployed `paystack-webhook` v18 still accepts the deprecated `x-paystack-signature` fallback. The old PR #220 proposes a much larger database trust-boundary migration and is stale; do not merge it wholesale. Its Vault privilege changes, legacy-state guard and verifier role require independent review and a controlled migration plan.

## Recent source changes

- PR #267 merged exact-origin CORS hardening across 16 browser-facing Edge Functions. This is a repository merge only; no Supabase function deployment was performed.
- PR #268 is the clean current-main referral-revenue receipt trust-boundary rebuild. Its source validation and PostgreSQL 17 migration tests passed at its recorded head; the remaining workflow checks and independent security review must be confirmed before merge.
- Vercel build checks can be blocked by the Free-plan daily build-rate limit. No paid upgrade or workaround is authorized.

## Safe remediation sequence

1. Obtain independent review for PR #268, especially the dedicated NOLOGIN `BYPASSRLS` executor role and the SQL functions it owns.
2. Reconstruct migration history and live schema provenance before applying any migration.
3. Preserve and compare all 22 deployed-only function sources; resolve source-only and deployed-only inventories deliberately.
4. Prepare staged, exact-head deployment plans for the CORS and payment trust-boundary fixes. Confirm required provider secrets and callback behavior before production rollout.
5. Re-run read-only verification after each approved deployment; retain proof of exact function versions, migration versions, queue state and payment reconciliation.

**Release decision:** not production-ready. This snapshot identifies real work remaining; it does not authorize or perform production changes.


### Verifier query-shape review (source-level)

The deployed/source v22 verifier does more work after the database query than the SQL plan alone shows:

- It pages through the candidate set in 250-row offset windows until it has found up to 10 stale records, with a maximum of one selected record per source name.
- Deadline expiry and the 30-day staleness test are evaluated in application code after each page has been fetched, rather than being fully expressed in the database predicate.
- The source-verification predicate `source_verified IN (false,true)` admits both boolean values and is therefore non-selective. Removing it would clarify intent but would not by itself reduce the candidate scan.
- The query sorts by `deadline_at ASC NULLS LAST, created_at ASC`; the existing organisation/current-status index does not match that ordering, and the query does not filter current-status state.

This confirms that the most useful next verifier optimisation is likely a query/RPC redesign that applies deadline and stale-check eligibility in PostgreSQL and preserves the one-per-source fairness rule without repeated offset scans. Any JSONB expression/index or claim-RPC design must be benchmarked against a representative staging dataset, including null deadlines, malformed/missing timestamps, duplicate source names, concurrent importer updates and rows changing status during a claim. No index or function change is proposed as production-ready from this evidence alone.

For the general task worker, the organisation-scoped claim overload filters by organisation, availability, attempts, task family, approval state and queued/expired-running lease state, then orders by priority and creation time before `FOR UPDATE SKIP LOCKED`. The current sequential scan/sort plan warrants separate staging comparisons of partial queued and expired-running indexes or a two-branch candidate query. Preserve the existing lease, approval and browser-submission exclusion semantics; do not replace the claim with an unlocked read/update sequence.



### Additional live database workload findings (read-only, 31 Dec 2026)

The live PostgreSQL 17 project was confirmed `ACTIVE_HEALTHY`. `pg_stat_statements_info.stats_reset` is 2026-12-15 11:07:19 UTC, so the following counters are cumulative over roughly 16.4 days and must not be interpreted as 24-hour rates:

- `public.velora_sync_sector_opportunities_to_revenue_pipeline()`: 966 calls, 14,530,552 ms total execution, 15,042 ms mean execution. This is a substantial additional database hot spot.
- The verifier's PostgREST candidate page query: 80,588 calls, 12,915,119 ms total, 160 ms mean. Its high cumulative cost is driven partly by call volume; the 500 timeout evidence remains a distinct tail-latency issue.
- The organisation-scoped `velora_worker_claim_jobs` PostgREST call: 2,943 calls, 1,551,743 ms total, 527 ms mean.
- Live table estimates: `sector_opportunities` 68,712 live / 10,811 dead tuples; `automation_jobs` 5,857 live / 633 dead tuples. Autovacuum/analyze timestamps are available in the database snapshot; these estimates are not exact row counts.

The deployed `velora_sync_sector_opportunities_to_revenue_pipeline()` definition was read from `pg_proc` (read-only). It is a `SECURITY DEFINER` PL/pgSQL function with an empty search path, but its source definition was not found in the current repository search. It selects up to 100 newest `sector_opportunities` for one hard-coded organization, filters status/source/type in SQL, and performs a correlated `NOT EXISTS` against `global_revenue_pipeline` before inserting. Its exact read-only `EXPLAIN` shows a Parallel Seq Scan over `sector_opportunities` (estimated ~35,796 rows per worker), a sort on `created_at DESC`, and a nested-loop anti-join; the dedupe side correctly uses the unique `(organization_id,dedupe_key)` index. This indicates the primary candidate bottleneck is the source-table candidate selection/order, not the revenue-pipeline dedupe lookup.

The repository currently lacks a matching source-controlled definition for this deployed function. Treat it as a high-priority deployed-only database object: preserve and reconstruct the exact deployed definition, establish its ownership/ACL/dependencies and migration provenance, then benchmark a semantically equivalent candidate-selection index or rewrite on a production-like staging copy. Do not replace the hard-coded organisation scope, alter its SECURITY DEFINER privileges, or apply a production index/function migration as part of this read-only investigation. Any reconstructed source must explicitly resolve tenant scoping before changing the current behaviour.


The same read-only catalog inspection confirms the deployed revenue-sync function is owned by `postgres`, has `SECURITY DEFINER` enabled, an empty `search_path`, and explicit EXECUTE grants only to `postgres` and `service_role` in its current ACL. The function has no matching source file found in the repository search. These are important privilege facts for reconstruction; do not broaden execution grants or change ownership as part of optimisation.


## Release recheck update — 2026-12-31 20:33 UTC

### Deployed source recovery

- Retrieved and archived all 22 deployed-only Edge Function source snapshots under `docs/recovered-edge-functions/` in PR #271. They remain outside the deployable `supabase/functions/` tree; no production function was changed.
- Retrieved the live PostgreSQL definition for `public.velora_sync_sector_opportunities_to_revenue_pipeline()` and corrected its archive in PR #270. A character-for-character comparison of the archived function text against current `pg_get_functiondef` now passes; its MD5 fingerprint remains `105935d5b86a61934164c3c579f20871`.
- Independent security review remains outstanding for PR #268, #270, #271 and the existing Paystack trust-boundary PR #220. PR #220 is 274 commits behind current main and must not be merged wholesale.

### Vercel deployment and route recheck

- The latest READY production deployment is still based on main commit `f7ebe78f9415d193d3b07409e8c4afc3ec6af77f`, while the current repository main baseline is `2674f4b07e1d86e12d81640abbb7b2a2d59040f9`. Production therefore does not yet contain the current main commit.
- Recent preview deployment records for PR work are CANCELED. The linked Vercel project is still constrained by the Hobby/Free daily build quota; no paid upgrade or quota bypass was attempted.
- Read-only HTTP checks of the existing production `/`, `/auth.html`, `/store.html`, `/referral-revenue-engine.html` and `/application-command-centre.html` returned HTTP 200. This verifies static route availability only, not authenticated workflows or backend end-to-end behaviour.
- Vercel's last-24-hour runtime-error query returned no runtime errors. This does not prove that payment, email, discovery or submission workflows are correct.

### Payment and email recheck

- Current live policy row remains `email_enabled=false`, `auto_send_enabled=false`, `auto_negotiate_enabled=false`, `max_auto_emails_per_day=0`, and `approval_required_for_external_messages=true`.
- The 10 current store orders are all `pending`; none has `paid_at`. No verified receipt rows were returned from the revenue ledger.
- Current source for `paystack-webhook` still contains a legacy `x-paystack-signature` fallback. The modern-signature-only isolation design is in PR #220, but that PR is 274 commits behind main and requires current-head independent review, production-equivalent staging, a genuine test-mode webhook delivery, and rollback validation. Do not enable or claim payment completion before those gates pass.
- No payment, email, outreach, application submission, production migration, or Edge Function deployment was performed during this recheck.

### Staging environment status

- A second active Supabase project exists but has no migration ledger entries, Edge Functions, or user tables and is not labelled as Velora staging. It was not modified or assumed to be an approved staging target.
- Production performance fixes therefore remain unbenchmarked in a confirmed staging environment. The current query plans and pg_stat_statements findings remain remediation targets, not production DDL authorization.


### Queue and scheduler refresh — 2026-12-31 20:35 UTC

- `application_preparation_jobs`: 2,107 queued, all still deferred more than 30 days; 252 ready. `job_applications`: 2,997 queued and 275 ready for review.
- `sector_opportunities.current_status_verification`: 932 verified open, 79 verified not open, 67,723 unverified, and 1 legacy `verified` state. This is not evidence that the 67,723 unverified records are open or eligible.
- `velora-application-preparer-5m` and `velora-email-auto-sender-5m` remain inactive. The requeue and sector source verifier schedules remain active at five-minute intervals despite the verifier job's “15m” name.
- Do not activate preparation or email sending: the current fresh-open claim gate still needs verified, timestamped source state, and the external email policy remains fully disabled.


## Migration provenance recheck — 2026-12-31 20:50 UTC

The initial comparison by filename timestamp alone overstated the number of definitely unapplied migrations. The live `supabase_migrations.schema_migrations` ledger stores both a version and a name, and some repository filenames use a different timestamp from the live ledger version.

A read-only content comparison was therefore performed for repository files whose migration slug matched a live ledger name:

- Live ledger: 154 rows; repository: 41 migration files.
- Three repository migration timestamps match a live ledger version exactly: `20261217203533`, `20261218035445`, and `20261223202503`.
- Twelve repository migration slugs match a live ledger name. Of these, seven SQL bodies match the stored live ledger statement exactly after newline normalization:
  - `founder_action_approval_queue`
  - `evidence_backed_portal_submission_confirmation`
  - `require_completed_handoff_for_submitted`
  - `worker_heartbeat_and_retry_jitter`
  - `submission_case_documents_and_heartbeat`
  - `refresh_canadabuys_triage_tasks_from_verified_open_source`
  - `application_preparation_enablement_rpc`
- Five same-name migrations have differing SQL bodies and require a line-by-line provenance review before they can be treated as equivalent:
  - `add_structured_opportunity_evidence_states`
  - `commercial_application_contract_lifecycle`
  - `submission_operations_observability`
  - `unified_submission_case_execution`
  - `reconcile_canadabuys_official_csv_records`
- Twenty-nine repository migration files have no same-name live ledger row in the current comparison.

**Interpretation:** this does not prove the 29 migrations were never applied. They may have been applied under different names, superseded, folded into other migrations, or omitted from the ledger for another reason. Likewise, a same-name but different SQL body is not proof of equivalence. The ledger's stored statements and current live schema/function/policy definitions must be reconciled before deciding what, if anything, needs a new migration.

**Safety:** no migration was replayed, inserted into the ledger, edited in production, or applied to either Supabase project. Do not run `supabase db push` or bulk replay the repository migration folder as a shortcut.


## Staging-only performance benchmark plan

This plan is preparatory. The empty secondary Supabase project has not been authorized as staging, and no production DDL, query rewrite, scheduler change or worker activation is authorized by this document.

### Preconditions

1. Obtain an explicitly approved staging project and confirm its owner, region, Postgres major version, extensions and resource tier.
2. Use a privacy-safe, representative snapshot or synthetic dataset that preserves realistic cardinalities, tenant distribution, status distributions, queue depth, null rates and duplicate rates. Do not copy secrets, personal applicant documents, access tokens or payment credentials.
3. Capture exact SQL and function definitions, current indexes, constraints, RLS and grants from the approved staging baseline. Record the snapshot date and schema fingerprint.
4. Run all variants in a transaction or disposable staging clone. Keep a rollback script and capture before/after schema fingerprints.
5. Never run candidate DDL or performance experiments against production.

### Workload A — opportunity source verifier

Production observation: the current verifier selection plan showed a parallel sequential scan and sort over an estimated ~34k qualifying rows before the bounded batch. The source-verification probe index exists, but its leading columns and the observed predicate/order do not fully satisfy the selection. The current verifier also makes multiple database calls and an external publisher request per record; database timeouts have been observed.

Benchmark:
- Reproduce the exact deployed selection SQL and its parameter values.
- Compare the existing plan with candidate indexes designed from the exact WHERE and ORDER BY clauses; do not create an index based only on the function name.
- Test realistic batch sizes 1, 5, 10 and 25, with publisher fetches stubbed separately from database time.
- Record planning/execution time, buffers, rows scanned/returned, lock waits, statement timeouts, p50/p95 latency, and freshness/coverage of records checked.
- Verify tenant filters and the semantics of current-status fields remain unchanged.

### Workload B — automation worker claim

Production observation: the org-scoped claim plan scans and sorts the automation queue before `FOR UPDATE SKIP LOCKED`; the current claim index begins with status/priority/availability rather than the org filter used by the scoped overload.

Benchmark:
- Replay concurrent claims for 1, 5 and 20 workers across multiple organizations.
- Compare existing indexes with candidate organization-first partial indexes derived from the exact claim predicate and ordering.
- Measure p50/p95 claim latency, rows scanned, lock waits, duplicate claims, starvation by priority, retry correctness and fairness between organizations.
- Confirm approval gates, task-family filtering, max attempts, availability and expired-lock handling are identical.

### Workload C — opportunity-to-revenue synchronization

Production observation over approximately 16.4 days of cumulative `pg_stat_statements`: 966 calls, ~14,530,552 ms total, ~15,042 ms mean for `velora_sync_sector_opportunities_to_revenue_pipeline()`. The current selection uses a fixed organization ID, filters status and URL, orders newest first, excludes job/freelance records, and anti-joins on the unique organization/dedupe key. The function is `SECURITY DEFINER` with an empty search path and a restricted EXECUTE ACL.

Benchmark:
- Preserve the current function owner, SECURITY DEFINER boundary, search_path, ACL, tenant scope and dedupe behavior in the first benchmark variant.
- Capture the exact query plan and buffer profile; test candidate partial/composite indexes and a bounded incremental selection strategy only in staging.
- Measure total runtime, rows considered, rows inserted, conflict count, duplicate prevention, WAL, index size and impact on concurrent source ingestion.
- Do not alter the hard-coded tenant scope as an optimization. Tenant-scope redesign is a separate security/architecture decision.

### Acceptance gates

A candidate is eligible for a reviewed migration only if:
- It materially improves p95 latency and scanned rows on a representative dataset, with repeated runs and variance reported.
- It causes no change to result sets, tenant isolation, RLS, approval/handoff rules, receipt integrity, ordering semantics or deduplication.
- It has bounded storage/write amplification and no unacceptable impact on ingestion.
- The migration is additive, reversible where feasible, lock-aware and includes a rollback plan.
- Independent security review and explicit production change authorization are complete.

Attach raw `EXPLAIN (ANALYZE, BUFFERS, SETTINGS)` outputs, workload parameters, dataset fingerprint, index size, before/after metrics and reviewer disposition to the eventual implementation PR. No index is recommended for production until these tests are complete.
