# Production security census follow-up — 2 January 2027

Status: read-only production inspection; no production changes made.

Repository baseline: `main` at `31870ad84cab245d801a962eade839aeeccf4306`  
Supabase project: `gecptrxvdjwdtlktmmry`  
Database: PostgreSQL 17.12, `eu-west-1`

## Executive summary

The production project is `ACTIVE_HEALTHY`. The live migration ledger contains 154 entries and ends at `20261225002058`. This is consistent with the earlier baseline, but it is behind the current repository migration history.

The most important confirmed integrity gap is that the production `public.record_sector_source_run(...)` SECURITY DEFINER RPC remains executable by `authenticated`. It checks that the caller is signed in and belongs to the supplied workspace, but it accepts caller-supplied terminal status, run counts, importer key, and result summary. A workspace member can therefore forge operational importer telemetry through this RPC. These rows must not be treated as proof of source execution, provider authorization, opportunity status, or submission.

Current `main` already contains the ACL correction in:
- `supabase/migrations/20261227233000_restrict_source_run_recorder.sql`
- `supabase/migrations/20261229100000_revoke_authenticated_source_run_recorder.sql`

Both revoke execution from `PUBLIC`, `anon`, `authenticated`, and `service_role`; trusted server-side importers retain direct service-role table writes. The corresponding ACL and authenticated-boundary regression tests are checked in. Neither correction is present in the 154-entry production migration ledger. Do not apply either migration in isolation: the full production baseline and ordered migration rehearsal remain prerequisites.

## Private-schema RLS advisory — effective privileges checked

Supabase's live issue scan reports RLS disabled on:
- `private.uk_procurement_fetch_queue`
- `private.velora_platform_token_vault`

A separate read-only catalog check found:
- Neither table has a row-level policy.
- `anon`, `authenticated`, and `service_role` have no ordinary SELECT/INSERT/UPDATE/DELETE table privileges on either table.
- `anon` has no USAGE on schema `private`; `authenticated` and `service_role` do.
- The only direct table grants observed were to `postgres`.
- The repository's `supabase/config.toml` does not explicitly add `private` to API schemas. The live PostgREST exposed-schema setting was not readable in this inspection.

Therefore, the RLS-disabled finding is real, but this census did **not** demonstrate direct ordinary row access by the API roles. Do not describe it as a confirmed anonymous token-vault exposure. RLS remains an important defense-in-depth requirement; first establish the actual API schema exposure and every trusted function dependency, then design and rehearse a policy/privilege change. Do not blindly enable RLS without policies.

### Private UK procurement functions

Two invoker functions in `private` reference the UK procurement fetch queue:
- `private.velora_queue_uk_procurement_fetch()`
- `private.velora_process_uk_procurement_responses()`

Both currently have EXECUTE grants to `anon`, `authenticated`, and `service_role`, but neither is SECURITY DEFINER. `anon` lacks schema USAGE; authenticated has schema USAGE but lacks table CRUD privileges. The repository config does not explicitly expose `private`, and the live exposed-schema setting was unavailable. Do not claim the functions are externally callable until actual PostgREST schema exposure is verified. Their grants should nevertheless be narrowed to the intended trusted execution role in a rehearsed migration, with cron/worker compatibility tests.

### Platform OAuth token vault

The four public SECURITY DEFINER functions found referencing `private.velora_platform_token_vault` are:
- `velora_mark_platform_connection`
- `velora_read_platform_oauth_tokens`
- `velora_revoke_platform_oauth_tokens`
- `velora_store_platform_oauth_tokens`

The catalog reports EXECUTE for `service_role` only, not `anon` or `authenticated`. The store function checks workspace owner/admin membership before writing. No production grant or RLS change is proposed by this report.

## Other SECURITY DEFINER functions

The Supabase issue scan reports ten public SECURITY DEFINER functions executable by `authenticated`. A bounded definition review confirmed that each references `auth.uid()`; the task claim/report/heartbeat functions additionally scope work to workspace membership and/or the creator and use lease/lock predicates. The preparation-metrics function explicitly checks membership. The sync functions scope updates/inserts to the current user's records.

This is not a complete independent security review of every function branch or every input. Keep the independent review gate. Do not revoke all authenticated function execution wholesale: some are intended user-facing operations, and doing so could break application workflows.

## Current release gates

1. Recover an authoritative schema-only production dump and exact migration artifact/checksum provenance at one snapshot.
2. Reconcile the complete 154-entry live ledger against current `main`, including the source-run recorder correction and later source-run lease/finalization RPCs.
3. Reconstruct and rehearse the full sequence on disposable PostgreSQL 17.12 with Supabase roles/extensions, RLS, grants, policies, triggers, indexes, cron and storage.
4. Verify the private API schema exposure setting and test the UK queue functions through the actual intended execution path.
5. Run ACL tests proving authenticated callers cannot forge source-run terminal telemetry, while approved server-side importers retain their intended write path.
6. Obtain independent security-team review and explicit production-change approval before any migration or function deployment.

## Non-actions

This inspection executed read-only catalog queries only. It did not change tables, policies, grants, functions, data, secrets, schedules, Edge Functions, provider settings, or production configuration. No source fetch, application submission, outreach, payment, paid upgrade, or deployment was performed.
