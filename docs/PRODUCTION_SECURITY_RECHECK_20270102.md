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


### Supplemental Git-history/name reconciliation

A repository-history check found a historical tree at commit `f151cc7bd40ae28aa0263a0a882a204b6d165d11` (2026-12-26) containing 28 timestamped migration files. Twelve of those historical filenames have migration names that exactly match entries in the live 154-entry ledger. This is useful recovery evidence, but it does not prove that the checked-in SQL bytes are identical to the SQL body applied in production.

Across the current-main 62 migration filenames:
- 13 migration names exactly match a live ledger `name`.
- Only 4 filenames have an exact timestamp/version match.
- Therefore 9 name matches have a different repository filename timestamp from the live ledger version.
- 49 current-main filenames have no exact migration-name match in the live ledger.
- Conversely, 141 live ledger names do not exactly match a current-main migration filename.

The 13 exact name matches and their version comparison are:

| Current-main migration filename | Live ledger version | Exact version match |
|---|---:|---:|
| `20261217133000_add_structured_opportunity_evidence_states` | `20261217130542` | no |
| `20261218035445_founder_action_approval_queue` | `20261218035445` | yes |
| `20261218210000_commercial_application_contract_lifecycle` | `20261218182626` | no |
| `20261220150000_submission_operations_observability` | `20261220211658` | no |
| `20261220160000_evidence_backed_portal_submission_confirmation` | `20261220212025` | no |
| `20261220170000_require_completed_handoff_for_submitted` | `20261220212125` | no |
| `20261220180000_worker_heartbeat_and_retry_jitter` | `20261220212303` | no |
| `20261221005900_unified_submission_case_execution` | `20261220222651` | no |
| `20261221010000_submission_case_documents_and_heartbeat` | `20261220222711` | no |
| `20261223201500_reconcile_canadabuys_official_csv_records` | `20261223201753` | no |
| `20261223202503_refresh_canadabuys_triage_tasks_from_verified_open_source` | `20261223202503` | yes |
| `20261224124000_application_preparation_enablement_rpc` | `20261224123741` | no |
| `20261224232900_add_secure_sector_source_run_recorder` | `20261224232900` | yes |

The fourth exact version match is `20261217203533_fix_opportunity_review_queue_deadline_priority.sql`; its filename timestamp matches the ledger version, but its filename migration name does not match a live ledger name.

This demonstrates why a version-only comparison is insufficient and why a name-only comparison is also insufficient. A matching name is a recovery lead, not a checksum. A matching version with a different name requires original artifact inspection. A nonmatching name/version may represent an unapplied migration, renamed migration, generated migration, or missing artifact; the current evidence does not distinguish those cases.

Do not mark any of these artifacts as production-equivalent until the original applied SQL bodies/checksums or a consistent owner-authorized schema-only export establish the mapping.
