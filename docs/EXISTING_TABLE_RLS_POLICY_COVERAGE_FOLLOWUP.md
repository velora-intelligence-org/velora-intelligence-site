# Existing-table RLS policy coverage follow-up

**Audit date:** 2026-12-27  
**Project:** `gecptrxvdjwdtlktmmry` (read-only catalog inspection)  
**Related PR:** #129  
**Scope:** authenticated ordinary row grants versus applicable RLS policy commands. No application rows were read.

## Method and correction

For each public ordinary/partitioned table, the catalog query compared the effective `authenticated` SELECT/INSERT/UPDATE/DELETE table grant with `pg_policies.cmd` and the policy role list. The first exploratory query incorrectly compared PostgreSQL policy command names with internal ACL command letters and returned false negatives. That query is superseded by the corrected comparison below, which uses the policy command names `SELECT`, `INSERT`, `UPDATE`, `DELETE`, and `ALL`.

## Corrected result

| Privilege | Tables with grant | Matching policy command and role | No matching policy |
|---|---:|---:|---:|
| SELECT | 126 | 126 | 0 |
| INSERT | 118 | 118 | 0 |
| UPDATE | 109 | 108 | 1 |
| DELETE | 90 | 90 | 0 |

The only table with an authenticated UPDATE grant but no matching authenticated/public UPDATE or ALL policy is `public.organization_members`.

## organization_members detail

The live catalog reports:

- RLS enabled; table owner `postgres`; no FORCE ROW LEVEL SECURITY.
- Authenticated has SELECT, INSERT, UPDATE and DELETE table privileges.
- Policies present:
  - `membership_select_org` — SELECT, permits a user to see their own membership or an organisation membership when they are an owner/admin.
  - `membership_insert_admin` — INSERT, permits owners to add members and admins to add members with the member role.
  - `membership_delete_admin` — DELETE, requires owner membership.
- There is **no UPDATE policy** and no non-internal trigger on this table in the current catalog snapshot.

Consequently, the UPDATE table grant alone does not authorize ordinary authenticated row updates: RLS has no applicable UPDATE policy. This is a policy-coverage asymmetry, not evidence that authenticated users can update membership rows. It may be intentional to make membership role/identity immutable through direct table updates.

## Related function observations

The catalog scan found `private.is_org_member(uuid,text[])`, a SECURITY DEFINER helper with an empty search path. Its definition checks `organization_members` for the current `auth.uid()` and optional role membership. This is consistent with its use in membership policies, but it still merits independent review of EXECUTE grants and every caller.

Other functions referencing `organization_members` include organisation creation, application/submission queue RPCs and business-record guards. Their presence does not create a table UPDATE policy. No non-internal trigger is currently attached to `organization_members`.

## Disposition and next safe checks

1. Do not add an UPDATE policy merely to make the grant/policy counts align. First confirm whether direct membership edits are intentionally prohibited and whether any supported product flow requires them.
2. If direct UPDATE is intentionally unsupported, consider removing only the authenticated UPDATE table grant on `organization_members` after checking the application/API dependency map. This is a narrow candidate, not an applied change.
3. Review `private.is_org_member` EXECUTE privileges and its callers, including any SECURITY DEFINER call chain, for tenant scope and argument validation.
4. Continue table-by-table review of the 68 anon and 87 authenticated non-RLS TRUNCATE/REFERENCES/TRIGGER/MAINTAIN grants. Catalog grants alone do not prove a reachable PostgREST or RPC execution path.
5. Validate any proposed ACL change in an isolated PostgreSQL 17/Supabase environment, then obtain independent security review before considering production authorization.

**No production grants, policies, functions, triggers, rows, migrations or schema objects were changed.** This follow-up records read-only catalog observations only.
