# PostgreSQL 17 production-baseline upgrade rehearsal feasibility

**Assessment date:** 2027-01-02  
**Repository:** `velora-intelligence-org/velora-intelligence-site`  
**Main commit inspected:** `067f211a722d5b7290f9f888a96a51105429ae7d`  
**Production project:** `gecptrxvdjwdtlktmmry`  
**Production engine:** PostgreSQL 17.12  
**Observed production migration ledger:** 154 entries; latest applied version `20261225002058`

## Decision

**A full production-baseline upgrade rehearsal is not yet reproducible from the currently available repository and CI inputs.** The existing PostgreSQL 17 jobs are valuable migration-specific regression tests, but they are not a replay of the complete production schema from the exact production baseline.

Do not describe the existing jobs as a full upgrade rehearsal, and do not apply repository migrations to production on the strength of those tests.

## Repository migration inventory

A read-only GitHub inventory of `supabase/migrations/` at the inspected main commit returned:

- 62 migration files in the current repository directory.
- 34 migration files with versions later than the observed production ledger head `20261225002058`.
- No duplicate migration version prefixes among those 62 files.
- The latest repository migration is `20270102090000_agent_runs_creator_rls.sql`.

This is a repository inventory, not proof that the 62 files represent all 154 production-applied migrations. In particular, the current repository directory does not provide a complete replay history from the live production baseline.

## Existing CI coverage

The `postgres-migration-test` job provisions PostgreSQL 17 and creates multiple separate test databases. It applies focused SQL fixtures and migration tests for individual trust boundaries, including source-run recorder ACLs, source-run lease/finalization, opportunity verification, manual revenue, and other targeted cases.

Those tests exercise important migration behavior. They do not currently:

1. Restore a schema-only snapshot of production at migration version `20261225002058`.
2. Replay every subsequent migration in one ordered transactionally faithful upgrade path.
3. Compare the resulting upgraded schema with a clean-install schema.
4. Validate the exact production role memberships, ownership, grants, extensions, and pre-existing objects as a single integrated end state.

## Required inputs before implementation

1. An access-controlled, schema-only PostgreSQL dump from production at a recorded migration-ledger snapshot. Exclude application rows, secrets, credentials, and personal data.
2. The matching complete migration ledger and a checksum for the schema snapshot.
3. A verified, ordered migration set from that baseline through the exact target main commit.
4. A disposable PostgreSQL 17.12-compatible runner with the required Supabase roles, extensions, and auth/storage schema contracts.
5. A clean-install fixture at the same target commit for schema convergence comparison.

The snapshot must be obtained through an authorized Supabase backup/export path. Do not attempt to bypass access controls, extract production secrets, or copy live customer data into CI.

## Planned rehearsal assertions

Once those inputs exist, the isolated rehearsal should:

- Restore the exact schema baseline and confirm the migration ledger.
- Apply every post-baseline migration exactly once, in strict version order, with `ON_ERROR_STOP`.
- Fail on missing dependencies, duplicate versions, unexpected pre-existing objects, or migration ledger mismatch.
- Compare schema objects, indexes, constraints, policies, grants, role memberships, function signatures/owners/SECURITY DEFINER settings, and triggers against the clean-install target.
- Run the existing SQL trust-boundary tests against the upgraded database, including source-run lease/finalization, creator-scoped agent RLS, and Paystack verified-receipt/webhook controls.
- Exercise Paystack legacy-state guards with both zero and non-zero paid-order/verified-receipt fixtures.
- Produce a machine-readable report containing commit SHA, migration versions and checksums, PostgreSQL version, test results, and rollback/restore evidence.
- Require independent security review before a separate production change proposal.

## Current release boundary

No production migration, SQL write, Edge Function deployment, secret change, scheduler change, or worker activation was performed as part of this assessment. The live production baseline remains unchanged.

This report records why the next safe step is acquiring the exact schema-only baseline and building the complete PG17 rehearsal—not replaying selected migrations or treating focused CI tests as proof of upgrade readiness.
