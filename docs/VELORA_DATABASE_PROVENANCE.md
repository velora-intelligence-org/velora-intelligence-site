# Velora Database Provenance

**Project:** `gecptrxvdjwdtlktmmry`
**Region:** `eu-west-1`
**Database:** PostgreSQL 17
**Repository migrations:** 43 SQL files at the current baseline

## Known provenance

The prior read-only drift baseline reported 154 live migration ledger entries while the repository
migration directory was much smaller. The repository cannot replay or infer all live history from
filenames. Every live object must be preserved unless its exact origin and current dependency set are
known.

## Required controls

- Reconstruct a versioned migration provenance map.
- Compare live schema objects, grants, functions, triggers, RLS policies, and indexes against source.
- Apply future migrations only after production-equivalent staging tests and explicit authorization.
- Test clean install and upgrade paths with PostgreSQL 17.
- Benchmark query plans before adding indexes or rewriting hot functions.
- Preserve `SECURITY DEFINER` boundaries and explicit `search_path` settings.
- Never weaken trigger or RLS guards to make an integration pass.

## Known hot areas

The prior baseline identified statement-timeout risks in source verification and task-worker queries,
plus a live revenue synchronization function that lacked repository provenance.

## Outstanding records

See `docs/PRODUCTION_DRIFT_BASELINE_2026-12-31.md` for the prior evidence snapshot. That snapshot is
historical and must be refreshed after authorized live read access becomes available.
