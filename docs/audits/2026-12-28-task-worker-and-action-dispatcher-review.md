# Velora task worker and action dispatcher review — 28 December 2026

## Scope and method

Read-only inspection of deployed Supabase Edge Function source and PostgreSQL function definitions, ACLs, cron schedule and run history. No endpoint was invoked. No task was claimed, email was sent, portal was accessed, record was changed, or production setting was modified.

## Deployed task worker

- `velora-task-worker` is ACTIVE, deployed version 37, `verify_jwt=false`, source SHA-256 `7615f5ad316e17c0ee34a8d61dc4cd8c5ead4ff5e52bf6f28b19f26f50f5286c`.
- It accepts POST only. Scheduled authorization compares the supplied `apikey` with the configured `velora_scheduler` secret; the scheduled workspace is hard-coded to the current Velora organization. The interactive path requires a Bearer session validated with `auth.getUser()`, and checks owner/admin membership.
- It uses the project service-role key internally, requires Gemini configuration, and has an explicit task-type allowlist. Interactive execution is owner/admin-only.
- Batch size is clamped to 1–2; the production cron sends batch size 1. Claims use a 300-second lease, unique worker ID, `FOR UPDATE SKIP LOCKED` in the private claim routine, and a heartbeat every 60 seconds.
- The database claim predicate excludes task families `application_submission` and `submission_execution`, requires `approved_at` when `requires_human_approval` is true, checks attempts and availability, and reclaims expired running leases. The finish routine requires the job still be running and owned by that worker ID. Public RPC and private implementation execute privileges are restricted to `service_role`; anon/authenticated have no execute privilege.
- Worker output is explicitly a draft for human review. The worker does not browse or submit, contact clients, write repositories, deploy, pay or sign. It runs structural checks and a second AI consistency pass using the same provider/model; the code correctly labels this as neither independent factual verification nor independent review. Stored artifacts are written under the organization/job path in the task-artifacts bucket and marked as requiring human review.
- Opportunity screening deterministically preserves source-provenance status and forces eligibility verification false. It does not promote provenance into current-open or eligibility verification.

## Task worker scheduling and reliability

- Cron job 32, `velora-task-worker-10m`, is active with schedule `7-59/5 * * * *` (every five minutes at the configured minute offsets). It invokes the deployed function with the scheduler secret, the fixed workspace ID and batch size 1.
- Seven-day run history: 1,181 succeeded and 164 failed. All sampled failures are `job startup timeout`; latest failure was 2026-12-28 16:42 UTC. Latest success was 22:12 UTC. Successful runs averaged 0.66 seconds, maximum 32.71 seconds; failures averaged 27.61 seconds, maximum 257.50 seconds. This pattern is consistent with the previously observed platform/cron startup-timeout cluster, but does not prove its root cause.
- No cron change or worker invocation was made. Current successful recent runs do not erase the historical failure rate or prove backlog completion/throughput.

## Task queue control

- `velora-task-queue-control` v11 requires an authenticated session and owner/admin membership. It validates task types and sectors, validates linked opportunity ownership, limits input references to 20, records creator and audit events, and supports bounded retry/cancel transitions.
- Sensitive task types including application drafts, proposals, client delivery/follow-up, negotiation, business development, investment screening, grant screening and procurement bid screening are forced into `waiting_human`. The database claim predicate additionally requires `approved_at` before a human-approval task can run.
- The queue API exposes only a subset of the worker's larger allowlist; this is a conservative capability mismatch, not an unsafe expansion.
- The claim routines have two overloads: organization-scoped and unscoped. Both are SECURITY DEFINER, but execution is granted only to `service_role`. The deployed worker uses the organization-scoped overload. Keep the unscoped overload service-role-only; consider removing it if no trusted internal consumer requires it, and test that no public/authenticated grant is introduced.

## Action dispatcher — unresolved consequential-action risk

- `velora-action-dispatcher` v7 validates the user session and requires workspace ownership. Email execution requires an approved action, action type email/negotiation, recipient/subject/body, and workspace `email_enabled=true`; it uses the connected Gmail token and records provider message ID after Gmail accepts.
- Portal execution does not submit a form: it records a manual handoff and returns a human continuation instruction. A connector marked as submit-capable but without an executable adapter is explicitly blocked.
- **P1: email execution is not concurrency-safe or retry-safe.** The function reads `status='approved'` and `executed_at IS NULL`, sends the Gmail request, and only afterward updates the action as executed. There is no atomic compare-and-set/claim before the external send, no unique send-attempt ledger or provider idempotency key, and the update result is not checked. Two concurrent requests can both pass the precondition and send duplicate messages. If Gmail accepts but the response is lost or the function times out, the action can remain approved and a retry can send again.
- Remediation candidate: implement a database-owned atomic action claim/lease with a unique attempt ID and state transition from approved to sending; only the holder may send. Persist provider response or an explicit `send_uncertain` state on ambiguous outcomes; never automatically retry an uncertain send. Reconcile against Gmail by immutable provider message/thread evidence before any operator-authorized retry. Check and handle every database write. Add concurrency, timeout-after-provider-acceptance, duplicate-request and recovery tests.
- Current read-only policy snapshot in prior audit showed email automation disabled and external approval required; no live outreach was performed. The dispatcher still needs the code-level race fixed before any future activation, even with policy currently disabled.

## Decision

The worker's draft-only posture, owner/admin checks, claim lease, approval predicate and human-review labelling are positive controls. Its active cron has a material historical startup-timeout count, though recent runs recovered. The action dispatcher email path is **not safe for activation** until atomic send claiming and uncertain-outcome reconciliation are implemented and independently tested. No production readiness or revenue claim follows from this review.
