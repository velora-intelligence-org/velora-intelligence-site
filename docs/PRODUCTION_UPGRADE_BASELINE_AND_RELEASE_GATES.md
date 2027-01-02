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
