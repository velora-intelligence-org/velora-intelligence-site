# Production Security Recheck — 2027-01-02

## Scope and method

This is a second, read-only production catalog check following the security census merged in PR #401. It was run against Supabase project `gecptrxvdjwdtlktmmry` on 2027-01-02. The project reported `ACTIVE_HEALTHY`, PostgreSQL `17.12.0.002`.

Only catalog metadata, effective privileges, migration version metadata, and schema/table inventory were queried. No rows containing application data, credentials, tokens, or personal records were selected. No DDL, grants, function calls, migrations, deployments, scheduler changes, or provider requests were made.

## Confirmed live findings

### 1. Legacy source-run recorder remains callable by authenticated users

The live function `public.record_sector_source_run(uuid,text,text,text,text,text,integer,integer,integer,integer,integer,integer,text,jsonb,timestamptz,timestamptz)` is `SECURITY DEFINER`.

Its live ACL is:

```
{postgres=X/postgres,authenticated=X/postgres}
```

Effective privilege checks returned:

| Role | EXECUTE |
|---|---:|
| anon | false |
| authenticated | true |
| service_role | false |
| postgres | true |

This confirms that the production ACL has not yet adopted the current-main revocation. The function body remains the previously inspected member-authenticated recorder that accepts caller-supplied terminal status and counts. A workspace member may therefore be able to forge source-run telemetry. Such telemetry must not be treated as proof of provider execution, source authorization, opportunity status, or application submission.

Current main contains the revocation migration files:
- `supabase/migrations/20261227233000_restrict_source_run_recorder.sql`
- `supabase/migrations/20261229100000_revoke_authenticated_source_run_recorder.sql`

Neither version appears in the live migration ledger snapshot. The current-main PostgreSQL 17 test suite includes recorder ACL and trust-boundary tests and passed on the post-merge main commit for PR #401. This does not change production.

### 2. Private UK procurement worker function ACLs remain broad

Both functions are invoker functions (`SECURITY INVOKER`, not `SECURITY DEFINER`):
- `private.velora_queue_uk_procurement_fetch()`
- `private.velora_process_uk_procurement_responses()`

The live effective EXECUTE checks returned true for `anon`, `authenticated`, `service_role`, and `postgres` on both functions. The functions have a null explicit ACL, consistent with default PUBLIC execute privileges.

The `private` schema USAGE checks returned:
- `anon`: false
- `authenticated`: true
- `service_role`: true

The live PostgREST exposed-schema setting could not be read through the available database interface. Repository configuration does not explicitly expose `private`, but that is not a substitute for confirming the live API setting. Therefore this is a confirmed excessive function ACL and an unresolved reachability question—not proof that the functions are externally callable through PostgREST.

Current main contains `supabase/migrations/20261226233000_restrict_private_uk_procurement_worker_exec.sql`, and the PG17 CI suite tests that these worker RPCs are postgres-only. The production migration ledger does not show that migration version as applied.

### 3. RLS-disabled private tables remain catalog-visible, without ordinary API table grants

Across the inspected `public` and `private` schemas, 161 ordinary/partitioned tables were returned. Exactly two tables had RLS disabled:
- `private.uk_procurement_fetch_queue`
- `private.velora_platform_token_vault`

The targeted privilege inventory found no ordinary `SELECT`, `INSERT`, `UPDATE`, or `DELETE` grants to `anon`, `authenticated`, or `service_role` on either table. This check does not establish absence of every possible indirect access path (for example, privileged function behavior), but it does not demonstrate direct table access through ordinary API grants.

Several RLS-enabled tables had no policies. The public tables returned by the no-policy/API-grant check had grants only to `service_role`; no `anon` or `authenticated` table grants were returned. The result is a catalog hardening item, not evidence of direct public row exposure. Do not add permissive policies or blanket-enable RLS without reviewing each table's owner, intended service access, function dependencies, and actual API exposure.

## Migration-set reconciliation (same snapshot)

- Live migration ledger entries: 154.
- Current-main timestamped SQL migration files: 62.
- Exact version matches: 4.
- Current-main file versions absent from the live ledger: 58.
- Latest recorded live version: `20261225002058`.

This is a version-set comparison only. It does not establish that all 58 files are safe, ordered, complete, or intended to be applied. The live ledger also contains 150 versions with no exact matching current-main filename; those historical migration bodies and checksums still require authoritative recovery. No migration should be replayed or cherry-picked solely from this comparison.

## Safe next steps

1. Obtain an owner-authorized schema-only production export and exact applied migration artifact/checksum provenance at a single consistent snapshot. Exclude table rows, secrets, and personal data.
2. Reconcile every live ledger version with its original SQL body and checksum; explain every missing, renamed, or superseded migration before preparing an ordered recovery set.
3. Confirm the live PostgREST exposed schemas from the Supabase dashboard/API configuration, then test private-schema reachability without invoking worker functions or changing configuration.
4. Rehearse the complete ordered migration set on disposable PostgreSQL 17.12 with the relevant Supabase roles, extensions, policies, grants, triggers, storage and cron objects. Run clean-install, upgrade, ACL, RLS, and rollback tests.
5. Obtain independent security-team review and explicit production authorization before applying any production changes.

## Explicit non-actions

No production grants, RLS flags, functions, tables, migrations, data, secrets, Edge Functions, cron schedules, provider settings, or deployment targets were changed. No live source fetches, applications, outreach, payments, purchases, or paid upgrades were performed.

## Release decision

**Not production-ready.** The authenticated SECURITY DEFINER source-run recorder remains executable in production; private worker function ACLs are broader than the intended postgres-only design; and the migration provenance mismatch remains unresolved. CI success on current main is evidence about the isolated test environment, not production schema convergence.
