# Public-schema non-RLS privilege triage

**Audit date:** 2026-12-27  
**Project:** `gecptrxvdjwdtlktmmry`  
**Related PR:** #129  
**Scope:** read-only PostgreSQL catalog review of effective table privileges. No application rows were read and no production changes were made.

## Summary

A follow-up query classified the public-schema tables that have effective `TRUNCATE` privilege:

| Role / category | Tables |
|---|---:|
| `anon`: TRUNCATE and no ordinary row privilege (SELECT/INSERT/UPDATE/DELETE) | 65 |
| `anon`: TRUNCATE plus at least one ordinary row privilege | 3 |
| `authenticated`: TRUNCATE and no ordinary row privilege | 18 |
| `authenticated`: TRUNCATE plus at least one ordinary row privilege | 69 |
| Tables with TRUNCATE for both roles and RLS disabled | 0 |

All 150 inspected public ordinary/partitioned tables are RLS-enabled and owned by `postgres`. The table ACLs are stored ACLs; the catalog does not preserve enough per-object provenance to determine from the ACL text alone whether each grant was originally inherited from the owner's default ACL or later granted explicitly. Do not label every stored grant as an intentional table-specific grant.

## Anonymous role: three row-access overlaps

The only three tables where `anon` has both TRUNCATE and an ordinary row privilege are:

- `marketplace_project_briefs`
- `marketplace_provider_profiles`
- `marketplace_service_offerings`

For all three, the only ordinary row privilege is SELECT. Each has a SELECT policy applying to `anon,authenticated`:
- project briefs: open records or the buyer's own records;
- provider profiles: published profiles or the user's own profile;
- service offerings: published offerings or the provider's own offerings.

The other INSERT/UPDATE/DELETE policies on these tables apply to `authenticated`, not `anon`. Effective privilege checks show `anon` has no INSERT, UPDATE or DELETE grant on these three tables. A fourth table, `store_products`, has anon SELECT but is not in the anon-TRUNCATE overlap.

This confirms that ordinary anonymous row access is narrow and policy-scoped in these cases. It does not demonstrate that the non-RLS TRUNCATE privilege is exposed as a callable PostgREST operation.

## ACL and API interpretation

- `TRUNCATE`, `REFERENCES`, `TRIGGER` and `MAINTAIN` are not constrained by row-level security.
- `anon` and `authenticated` are PostgREST execution roles, not direct-login PostgreSQL users.
- The inspected Supabase CLI repository config does not declare the Data API's exposed schema list; that setting is configured at the project/API level. Therefore this repository config cannot establish which tables are REST-exposed.
- The catalog grants prove effective PostgreSQL privileges, not that a reachable PostgREST, RPC or Edge Function route can execute a TRUNCATE statement.
- A stored table ACL does not by itself distinguish inherited default privileges from a later explicit grant. Review owner-specific default ACLs and creation history before deciding provenance.

## Remediation order

1. Obtain the project's authoritative Data API exposed-schema configuration and verify the actual PostgREST surface.
2. Inventory SECURITY DEFINER functions and Edge Functions that could issue SQL under API-role or owner privileges; trace indirect calls and authorization.
3. Map each of the 68 anon and 87 authenticated TRUNCATE grants to its actual use and creation provenance.
4. Preserve the three public marketplace SELECT routes and all legitimate authenticated row-level flows unless a separate product dependency review justifies a change.
5. Design least-privilege revokes for unnecessary non-RLS privileges, with explicit role/table scope and regression tests, in an isolated PostgreSQL 17/Supabase environment.
6. Obtain independent security review before any production authorization or change.

**Disposition:** privilege-hardening review remains open. No exploitable REST/RPC path has been demonstrated. No grants, policies, functions, triggers, rows, migrations or schema objects were changed.
