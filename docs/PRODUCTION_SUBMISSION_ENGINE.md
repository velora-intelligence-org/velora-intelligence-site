# Velora production submission engine — integrated phase 1

## Architecture decisions

Velora already has durable PostgreSQL execution infrastructure. This implementation extends the existing \`automation_jobs\`, \`job_applications\`, \`velora_action_requests\`, \`velora_portal_submission_attempts\`, \`velora_action_audit\`, \`commercial_applications\`, \`commercial_contracts\`, and \`sector_opportunities\` tables. It does not create the ZIP's isolated \`velora_se\` schema or a second queue.

The existing \`velora_worker_claim_jobs\` RPC uses the private worker claim implementation. Existing application preparation uses \`velora_claim_application_preparation_jobs\`. Existing Gmail sending remains in \`velora-email-auto-sender\`; this phase does not send new email or enable ATS connectors.

## Email uncertainty reconciliation

The deployed velora-email-reply-monitor may inspect Gmail Sent for actions already marked send_uncertain. A candidate is surfaced only when recipient and subject match exactly, Gmail's internal timestamp is within ten minutes of the action's last update, and exactly one candidate exists.

A unique match is **review evidence only**. The monitor does not change the uncertain action, portal attempt, application status, or audit history on that basis. Zero or multiple candidates remain unresolved. No automatic retry or resend is performed. A human must review the evidence and decide the next permitted action; Gmail Sent presence does not prove recipient delivery or employer submission.

The existing reply monitor continues tracking replies and bounces on known Gmail threads. Gmail Sent evidence establishes only provider acceptance, not delivery or employer acknowledgement.

## Operations view

Migration \`20261220150000_submission_operations_observability.sql\` adds two indexes and a read-only \`security_invoker\` view over existing tables. It separates prepared, queued, awaiting-review, provider-accepted, uncertain, pending-reconciliation, failed and evidence-confirmed submission counts and reports connector, queue, commercial, contract and payment-evidence metrics.

The migration is additive and has explicit rollback statements. It does not alter or delete existing rows.

## Run and deploy

- Tests: \`node --test tools/test-submission-reconciler.mjs\`
- Source validation: \`node tools/validate-site.mjs\`
- Contract tests: \`node tools/test-source-contracts.mjs\`
- Apply the migrations only after the exact live schema and RLS review. The worker lease migration has an exact rollback SQL file under `docs/rollback/`.
- Deploy \`supabase/functions/velora-email-reply-monitor\` with \`index.ts\` and \`core.mjs\`.
- The existing active cron job \`velora-email-reply-monitor-10m\` invokes this function; no additional schedule is needed.

## Known limits

- This phase reconciles Gmail Sent evidence for uncertain messages; it does not prove recipient delivery or employer application receipt.
- No applicant-accessible Greenhouse/Lever/Workday/Ashby API has been verified. Existing portal connectors remain disabled.
- No real external application was submitted by this phase.
- Portal handoff remains a user-operated official destination workflow. After the user personally presses the portal's final submit button, the Command Centre now records the user's attestation through an authenticated, RLS-respecting RPC. A database trigger rejects any Submitted status without submitted_at, a reference or HTTPS receipt URL, and a completed handoff carrying the same authenticated user's confirmation evidence. This is an auditable user confirmation, not independent employer verification.
- Freelance, tender, grant, supplier, RFQ and commercial workflows continue to use existing discovery and approval records; this phase adds operational visibility, not new provider adapters.
- The 20,000/day target is not measured throughput.


## Worker quality-review correction

The opportunity-screen worker now places its deterministic source verification and deadline controls at the beginning of the draft, before the quality-review input's 18,000-character truncation. This prevents long drafts from hiding required `source_verified` and `eligibility_verified` fields from the reviewer. The source control remains evidence-derived and does not upgrade verification status.


## Application-preparation throughput controls

The preparation worker now supports a caller-requested batch of up to 20 queue items per invocation, but the default remains one. Scheduled invocations with an empty request body can opt into a larger batch through the `VELORA_APPLICATION_PREPARATION_BATCH_SIZE` environment setting; an explicit request-body value takes precedence. Concurrent provider jobs are separately capped at five, with the default concurrency remaining one; the deployment setting `VELORA_APPLICATION_PREPARATION_CONCURRENCY` is clamped in code and cannot exceed five. The mapper preserves result order and tests the concurrency ceiling. These are bounded implementation controls, not a throughput claim: observed throughput still depends on invocation frequency, queue eligibility, CV extraction time, provider latency/quota, function execution limits, and retry/backoff. Do not set the profile's preparation gate or scheduler live based on this code change alone. The production profile remains disabled for automatic preparation until a staged benchmark, cost limit, and provider-capacity review are complete. Twenty successful external submissions per minute is a separate, provider-authorized workflow and is not enabled by this worker.
