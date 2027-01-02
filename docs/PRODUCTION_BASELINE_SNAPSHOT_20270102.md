# Production baseline snapshot — 2 January 2027

Status: **read-only inventory captured; isolated PostgreSQL rehearsal not yet complete**.

Project: `gecptrxvdjwdtlktmmry`  
Region: `eu-west-1`  
Engine: PostgreSQL `17.12`  
Repository baseline observed: `main` at `ad8e845c060f0b6e5587a2e4894a57713d2a060f`

## Database ledger

The live migration ledger contains **154** entries. Latest applied version: `20261225002058` (`add_bounded_grantsgov_eligibility_retry_queue_rpc`).

The following required RPC signatures were absent in the live catalog snapshot:

- `public.velora_heartbeat_source_run(uuid,text,jsonb)`
- `public.velora_finalize_source_run(uuid,text,jsonb)`
- `public.velora_list_verified_revenue_receipts(uuid)`
- `public.velora_record_manual_revenue(uuid,jsonb)`
- `public.velora_process_paystack_webhook(jsonb)`

This is a release blocker. Do not deploy source that depends on these functions or apply selected migrations out of order.

## Live table inventory

Supabase table inventory reported these row counts:

| Table | Rows reported |
|---|---:|
| `job_applications` | 3,272 |
| `sector_opportunities` | 70,294 |
| `application_preparation_jobs` | 2,359 |
| `automation_jobs` | 6,327 |
| `sector_source_runs` | 9,708 |
| `global_discovery_run_history` | 9,576 |
| `store_orders` | 10 |
| `global_revenue_ledger` | 0 |

These are inventory/tool-reported counts, not a transactionally consistent snapshot. A separate PostgreSQL statistics read reported 0 live tuples for `global_revenue_ledger`; no paid-order or verified-revenue claim should be inferred from these counts.

Application status grouping returned 2,997 `Queued` and 275 `Ready for review`. Preparation-job grouping returned 2,107 `queued` and 252 `ready`.

## Scheduler state observed

| Job | Active | Schedule |
|---|---:|---|
| `velora-application-preparer-5m` | no | `5-59/5 * * * *` |
| `velora-requeue-verified-application-preparation-5m` | yes | `1-59/5 * * * *` |
| `velora-sector-opportunity-source-verifier-15m` | yes | `2-59/5 * * * *` |
| `velora-global-work-application-queue-5m` | yes | `*/5 * * * *` |

The preparation worker remains disabled. The requeue job being active does not prove any queued record is eligible; eligibility requires owner opt-in and fresh `verified_open` evidence. The deployed sector verifier v22 lacks `current_status_verification` logic and therefore cannot itself restore verified-open status.

## Deployed Edge Function drift

Read-only deployed-source comparisons against current `main` found:

| Function | Deployed version | Finding |
|---|---:|---|
| `velora-sector-opportunity-source-verifier` | 22 | Source differs; deployed source lacks current-status classification and the current-main heartbeat/finalizer path. |
| `velora-grantsgov-detail-enrichment` | 14 | Source differs from current main. |
| `velora-browser-agent-queue` | 10 | Source differs; deployed code still references mutable `adapter_verification_evidence`. |
| `velora-application-preparer` | 16 | Source differs from current main. |
| `velora-scheduled-application-preparer` | 16 | Source differs from current main. |

No function was deployed or modified during this inventory. Reconciliation must wait for reviewed source, required database RPCs/migrations, exact-head CI, independent security review, and a tested rollback plan.

## Rehearsal completion gates

The rehearsal is **not complete**. The database connector returned a timeout for some broad catalog/table queries, and this inventory did not include a full schema-only production dump. Do not treat a partial table listing as a schema baseline.

Before any production migration:

1. Obtain a schema-only dump and complete ordered migration ledger from the same production snapshot.
2. Compare every live object, function signature, extension, role, grant, RLS policy, trigger, index, cron job, and storage policy against the source migration history.
3. Reconstruct the exact production baseline in an isolated PostgreSQL 17.12 environment.
4. Apply the complete pending migration sequence in order; never replay a hand-picked subset.
5. Compare the rehearsed schema to a clean install at the exact target commit and run trust-boundary, queue, and data-preservation tests.
6. Capture before/after row counts, constraints, grants, function definitions, cron state, and rollback/restore evidence.
7. Obtain separate production-change approval after independent review.

## Safety

This report records read-only observations only. No production migration, SQL write, Edge Function deployment, secret or schedule change, worker activation, queue mutation, live submission, outreach, or paid upgrade was performed.
