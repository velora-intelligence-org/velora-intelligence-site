# Action dispatcher source-to-production drift review — 28 December 2026

## Scope

Compared the currently deployed `velora-action-dispatcher` v7 source with `main:supabase/functions/velora-action-dispatcher/index.ts`, its shared outbound-email helper, and the live production database function catalog/migration history. Read-only only: no dispatcher invocation, email, OAuth refresh, migration, deployment or data mutation.

## Confirmed code drift

- Deployed v7 source SHA-256: `bca18018895523f7869b08fa9ddef9e462450137f6bbe7305209cfcb37b7ddd8`.
- Main branch source has a materially newer implementation. It imports `claimAndSendEmailAction` from `supabase/functions/_shared/outbound-email-safety.ts`, validates an owner-bound approval digest, rejects application email dispatch, checks suppression and prospect contact basis, and atomically claims the action before Gmail.
- Main branch's helper uses a conditional `UPDATE ... WHERE id=? AND status=? AND executed_at IS NULL RETURNING id` for queued actions, and an RPC `velora_claim_approved_email_action` for owner-approved actions. The email is sent only after the claim. Provider ambiguity becomes `send_uncertain`; after Gmail acceptance it calls `velora_finalize_action_email_send`, and if finalization fails it records or surfaces a no-retry reconciliation state.
- Main branch has explicit restricted-origin CORS. Deployed v7 uses wildcard `Access-Control-Allow-Origin: *` (while still requiring a valid bearer session). The wildcard should not be retained when the newer source is promoted.
- Main branch's portal path remains a manual handoff; it does not submit portal forms.

## Production database mismatch — deployment is not ready

- Production catalog query for `velora_claim_approved_email_action`, `velora_finalize_action_email_send` and related action-email functions returned no rows.
- Production migration history currently ends at `20261225002058`; no later action-email atomic-claim/finalization migration is present.
- Therefore, the newer main-branch dispatcher cannot safely be deployed as-is: its required database RPC dependencies are absent in production. Do not deploy it before a reviewed migration exists and the migration is staged, permission-tested, concurrency-tested and rollback-reviewed.
- Do not hand-create the missing RPCs in production. The source, migration, grants, ownership/approval digest, audit event requirements and finalization state machine must be reviewed together.

## Required release sequence

1. Recover and review the exact main-branch migration(s) implementing `velora_claim_approved_email_action` and `velora_finalize_action_email_send`; confirm no hidden dependency or mismatched signature.
2. Add explicit database invariants: only one claimant can move an approved action to `sending`; only the claimant/provider attempt can finalize; provider message IDs are unique; ambiguous provider acceptance never returns to a retryable approved state without positive reconciliation evidence.
3. Ensure OAuth/configuration errors before any provider call can safely release the claim; after the Gmail request begins, ambiguous transport/provider outcomes must remain `send_uncertain`.
4. Add concurrency tests with two simultaneous invocations; timeout-after-Gmail-acceptance; provider 5xx/invalid response; finalize-RPC failure; duplicate provider message ID; stale lease recovery; unauthorized approval digest; suppression race; and audit/history write failures.
5. Deploy migration and function only through approved staged release, verify the exact deployed source hash and RPC signatures/grants, and keep `email_enabled=false` until independent review and staged evidence pass.

## Decision

The earlier duplicate-send finding remains valid for the currently deployed v7 worker. The newer main-branch code appears to address the main race at source level, but it is not the deployed implementation and its required database RPCs are absent from the production catalog. This is a source/production parity blocker, not evidence of a live duplicate send. Email automation must remain disabled. No live email was sent and no production state was changed.
