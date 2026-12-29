# Global Source Registry Schema Compatibility and Security Audit

**Audit date:** 26 December 2026  
**Scope:** Read-only compatibility review of PR #103's proposed additive metadata migration against the current Supabase schema, followed by branch-only hardening.  
**Project:** `gecptrxvdjwdtlktmmry`  
**Status:** Candidate migration and disposable-database tests are in PR #103. Nothing has been applied to production.

## Executive result

The live `public.sector_source_registry` table has 24 existing columns. The candidate migration adds metadata without renaming or replacing existing fields. The follow-up hardening now:

1. Constrains UN M49 area codes to three-character numeric strings, preserving leading zeroes (for example, `004`). This validates format, not whether each code is currently assigned by UN Statistics.
2. Adds a protected `sector_source_verification_evidence` table. Only the server `service_role` receives table SELECT/INSERT privileges; ordinary `anon` and `authenticated` roles receive none.
3. Prevents direct inserts into `live_verified`, and prevents ordinary authenticated users from changing lifecycle verification fields.
4. Requires a successful evidence record matching the exact source row, organization, official HTTPS endpoint, and adapter version before a service-role update can set `live_verified`.
5. Derives `live_verified_at` from the matched server-created evidence timestamp. Changing the source endpoint or adapter version while live-verified requires fresh matching evidence. Leaving the live-verified state clears the current verification timestamp.

**This remains a candidate design.** The server-side evidence record is only as trustworthy as the service-role code that writes it. A future production adapter must create evidence only after it independently fetches and validates the official source response; caller-supplied source-run counts are not acceptable evidence.

## Existing schema observations

- The production table has 24 columns, including `organization_id`, `sector`, `source_name`, `source_type`, `source_url`, `enabled`, `health_status`, `coverage_scope`, `country_codes`, `rights_status`, `permitted_fields`, refresh interval and rate-limit metadata.
- The existing sector constraint is a 17-value internal taxonomy. ISIC Rev.4 A-U codes remain additive and do not replace the existing sector field.
- Existing RLS is workspace-scoped for ordinary source registry access. Membership-based UPDATE policy is not, by itself, a field-level lifecycle authorization rule.
- `public.record_sector_source_run(...)` accepts caller-supplied statuses and counts; those rows are operational telemetry, not independent proof of source delivery.
- A fresh read-only grants query confirmed `anon` had REFERENCES, TRIGGER and TRUNCATE, while `authenticated` had TRUNCATE, REFERENCES and TRIGGER in addition to workspace CRUD. These privileges are not needed for normal RLS-scoped use.

## Branch-only migration test coverage

A new isolated PostgreSQL 17 workflow reconstructs the observed 24-column registry shape and observed unsafe table grants, applies the metadata migration, reapplies it to check idempotency, applies the least-privilege grant correction, and tests:

- Valid three-digit M49 strings including leading zeroes.
- Rejection of two-character, four-digit and alphanumeric M49 values.
- Rejection of direct `live_verified` inserts.
- Rejection of lifecycle promotion and source endpoint changes by an ordinary authenticated role.
- Denial of ordinary authenticated reads from the protected evidence table.
- Rejection of evidence with a mismatched endpoint.
- Acceptance of successful evidence matching organization, source row, endpoint and adapter version.
- Evidence-derived verification timestamp and timestamp clearing when leaving `live_verified`.
- Removal of all direct table privileges from `anon`.
- Removal of TRUNCATE, REFERENCES and TRIGGER from `authenticated`, while retaining its SELECT/INSERT/UPDATE/DELETE grants for existing RLS policies.

These expanded checks are pending CI for the latest branch commit until the workflow reports success. The fixture reconstructs the observed table shape; it is not a full production database clone and does not prove every production RLS policy interaction.

## Verification limits and safety

- The live schema inspection was read-only.
- The candidate migration and new test fixture/workflow exist only on PR #103's feature branch.
- No migration was applied to Supabase production.
- No production source rows, statuses, credentials, scheduled functions, or deployments were changed.
- No live source endpoint was fetched by this migration test.
- The new evidence record is not populated by any production adapter yet; no source should be described as newly live-verified because this schema candidate exists.

## Decision

**Compatibility: structurally plausible. Candidate security controls: implemented in branch, pending isolated PostgreSQL CI. Production readiness: not approved.** Keep PR #103 draft and unmerged until the expanded migration workflow passes and the complete production policy interactions are tested.
