# Outbound email safety remediation — review plan

## Status

**Implementation branch only — not production.** This branch tracks the exact deployed dispatcher v7 source, confirms the repository auto-sender matches deployed v22, adds the shared fail-closed safety helper, reply-monitor suppression ingestion, a review-only whole-inbox delivery-notification scan, and tests. The migration has not been applied, neither Edge Function has been deployed, no email has been sent, and no policy or prospect record has been changed.

## Verified baseline

- `velora-action-dispatcher` v7 sends an approved email/negotiation action when the workspace policy has `email_enabled=true`. It verifies workspace ownership, approved action state, required message fields, and Gmail acceptance. It does not currently consult a shared suppression register or validate a business-outreach action against a live `global_sales_prospects` row.
- `velora-email-auto-sender` v22 checks the communication policy and requires `prospect_verified=true`, `contact_basis=public_business_contact`, a prospect ID, and a matching recipient in the action payload. It does not independently load and validate the referenced prospect row and does not consult a shared suppression register.
- `global-sales-prospecting.html` saves prospect records and prepares local draft text. It explicitly does not send messages.
- Current workspace policy was observed with email and auto-send disabled, auto-negotiate disabled, external-message approval required, and daily auto-send limit zero. Keep these settings unchanged.
- The nine previously investigated bounce/delay recipients could not be linked to action/prospect rows from available evidence. This proposal does not claim which route sent them.

## Implemented on this branch (not deployed)

### 1. Central suppression register

Implemented as `supabase/migrations/20261224235000_velora_email_suppressions.sql`. The suppression register is service-role-only and contains only indefinite, confirmed suppression reasons. Temporary delivery deferrals are kept separately in the review queue and are not suppression records.

Add a private, service-role-only table (proposed name: `velora_email_suppressions`) with:

- `id` UUID primary key
- `organization_id` UUID not null
- `email_normalized` text not null (lowercase, trimmed)
- `reason` enum-like checked text: `hard_bounce`, `complaint`, `unsubscribe`, `manual_do_not_contact`
- `status` checked text: `active`, `cleared`
- `source` text, `source_message_id` text, `source_thread_id` text
- `first_seen_at`, `last_seen_at`, `cleared_at`, `created_at`, `updated_at`
- unique key on (`organization_id`, `email_normalized`, `reason`) or a carefully reviewed upsert strategy.

Enable RLS. Revoke table access from `anon` and `authenticated`; grant only the service role required privileges. Do not add a public read policy. Keep the table in a schema reachable by the Edge Functions' server-side client, and verify Data API exposure and grants explicitly.

Temporary delivery deferrals remain in the review queue only; they are not written to the suppression register and do not create an automatic recipient hold in this implementation. Confirmed hard bounces, complaints, and opt-outs remain blocked until explicitly reviewed and cleared.

### 2. Shared recipient eligibility check

Implemented in `supabase/functions/_shared/outbound-email-safety.ts` and imported by both email routes. Lookup failures fail closed. The database trigger also restricts transitions into verified/approved states to the workspace owner or service role.

Before either manual or automatic Gmail send:

1. Normalize recipient and validate syntax.
2. Check the active suppression register for the same organization and normalized address. Temporary delivery notices are review-only and are not treated as suppression entries.
3. For `business_outreach`, fetch the live prospect by ID and organization.
4. Require exact normalized email match, a verified prospect state, an allowed public-business contact basis, and an explicit `approved_to_contact` state.
5. Reject `do_not_contact`, missing, stale, mismatched, or unverified prospect records.
6. Require human approval for external messages unless the existing policy explicitly permits the narrow automated category.
7. Fail closed on lookup errors; do not send when the register or prospect lookup is unavailable.

Do not infer consent from a public listing alone. Validate applicable local rules and provider policies. Job application and customer-invitation routes remain separate and retain their own controls.

## Not included in this branch yet

### Delivery-event ingestion and historical backfill

The reply monitor now records high-confidence hard bounces, complaints, and explicit unsubscribe replies through the service-role suppression RPC when an existing sent-action thread is matched. It also scans up to 500 recent Gmail delivery notifications and stores them in the private `velora_email_delivery_review` queue. Unmatched notifications remain review-only; the scan does not create suppressions or retry messages. The scan reports whether Gmail returned a next-page token, but does not yet page through beyond the first 500 messages.

Historical backfill and reliable reconciliation of the previously observed unmatched notifications remain follow-up work. Before any manual suppression, match the original outbound message and recipient with sufficient confidence.

- Permanent recipient/domain failures: create a hard-bounce suppression only when confidently linked.
- Complaints and explicit unsubscribe requests: create suppression only when confidently linked.
- Temporary delays/mailbox-full notices: currently review-only; expiring deferrals are not yet ingested automatically.
- Ambiguous notifications: manual review, no automated retry.

Never treat Gmail API acceptance as recipient delivery.

### 4. Auditing and idempotency

Record every attempted outbound decision with action ID, prospect ID, normalized recipient, route, decision, reason, policy snapshot, and provider message ID if accepted. Use unique provider message IDs for event ingestion and idempotent upserts. Do not automatically retry uncertain sends.

## Required tests before merge/deploy

1. Active hard-bounce suppression blocks manual dispatcher.
2. Active hard-bounce suppression blocks automatic sender.
3. Temporary delivery notices are retained in the review queue only and do not create an automatic suppression or retry; any future expiring-hold behavior requires a separately reviewed design and tests.
4. Unsubscribe/complaint blocks both routes.
5. Missing prospect, wrong organization, mismatched email, unverified prospect, or non-approved contact status blocks both routes.
6. Prospect marked `do_not_contact` blocks both routes.
7. Suppression/prospect lookup failure fails closed and sends zero messages.
8. Job application email and customer invite workflows retain their distinct existing gates.
9. Duplicate Gmail delivery notifications are idempotent.
10. Gmail acceptance remains labelled provider-accepted, not delivered.
11. Workspace policy disabled continues to produce zero sends.
12. RLS/security verification confirms only server-side service role can access suppression records.

## Rollout gates

- Implement in a separate feature branch and run static/unit tests.
- Review migration and RLS/grants before applying it to production.
- Deploy Edge Functions only after migration is applied and tests pass.
- Keep `email_enabled=false`, `auto_send_enabled=false`, `auto_negotiate_enabled=false`, and `max_auto_emails_per_day=0` until the owner separately approves any policy change.
- Perform a no-send dry run first and verify all expected holds/blocks.
- Do not retry the nine historical bounce/delay recipients automatically. Reconcile each event and suppression status first.

## Scope exclusions

No mass outreach, account rotation, portal bypass, automatic retry, automatic policy enablement, paid service, or change to unrelated Velora modules is included.
