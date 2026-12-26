# Trusted Source Verification Evidence Design

**Date:** 26 December 2026  
**Status:** Design gate for PR #103; not an implementation or production authorization.

## Why this is required

The current source registry has no trigger protecting lifecycle fields. Workspace members have an UPDATE policy and table-level UPDATE privilege. The current `public.record_sector_source_run(...)` routine is SECURITY DEFINER and accepts status and count values supplied by the caller. It checks authentication and workspace membership, but a successful-looking row is not independent proof that an official source was fetched.

The live database also grants `TRUNCATE` on `public.sector_source_registry` to `anon` and `authenticated`. RLS does not protect TRUNCATE. These privileges must be removed in a separately reviewed security migration.

## Evidence model

A future implementation should use a private, non-API-exposed evidence ledger. Do not add evidence to the editable source registry row or rely on a client-supplied boolean such as `verified=true`.

Each verification event should bind all of the following:

- Exact `organization_id` and `source_registry_id`.
- Canonical official endpoint URL and the evidence that the endpoint is controlled by the named source owner.
- Exact adapter identifier and immutable adapter version or code revision.
- Verification method (official API, open-data bulk feed, OCDS endpoint, RSS/Atom, or another documented permitted channel).
- Start/completion timestamps, HTTP/result status, and freshness window.
- Fetched, parsed, candidate, inserted, duplicate, rejected and error counts as measured by the trusted server process.
- Stable digest of the fetched response or a bounded manifest of record identifiers; do not persist secrets, authorization headers, or unnecessary personal data.
- Evidence outcome and machine-readable failure reason.
- Trusted writer identity and correlation/run identifier.

The evidence writer must be a server-side component that performs the fetch itself and writes measured outcomes. A user-facing client must not be able to insert or update evidence rows. A service-role key must never enter browser code or be returned to the user.

## Lifecycle transition contract

| Transition | Required evidence |
|---|---|
| discovered → policy_review | Source identity and official source URL captured |
| policy_review → documented | Terms/licence, permitted data, access method and rate limits reviewed |
| documented → approved_for_integration | Policy approval plus documented adapter plan |
| approved_for_integration → sandbox_tested | Successful controlled test against the official source |
| sandbox_tested → live_verified | Fresh production fetch, parser validation, non-zero usable records or an explicitly justified zero-result validation, and persisted trusted evidence |
| live_verified → degraded | Failed freshness or quality checks with recorded reason |
| any active state → blocked/retired | Explicit reason and auditable actor |

A health-check success alone must never produce `live_verified`. Nor should a source be marked live because a cron job ran or a caller inserted a successful source-run row.

## Database enforcement

Before implementing the guard, inspect every application call site that updates `sector_source_registry` and identify which metadata fields are legitimately user-editable.

Preferred shape:

1. Private evidence ledger with RLS enabled and no grants to `anon` or `authenticated`; only a narrowly scoped trusted server writer may create evidence.
2. Trigger on source registry lifecycle/evidence fields that validates a fresh successful evidence event for the same workspace, source ID, official endpoint and adapter version.
3. Prevent ordinary member updates from promoting lifecycle state or altering trusted evidence timestamps. Do not rely on a frontend-only disabled control.
4. Ensure evidence is append-only; corrections create a new event rather than rewriting history.
5. Expose a read-only, workspace-scoped summary through an RLS-respecting query/view. If using a view on PostgreSQL 15+, use `security_invoker = true`.
6. Keep the evidence ledger out of exposed schemas unless there is a documented need and a full grants/RLS review.

Do not implement a trigger that merely checks for any historical success row; it must validate recency and exact source/adapter binding. Also do not use `current_user` inside a SECURITY DEFINER trigger as proof of the original caller; the function runs as its owner. Prefer a narrowly scoped trusted write path and explicit privileges.

## Required automated tests

- Anonymous role cannot read, insert, update, delete, or truncate source registry or evidence.
- Authenticated non-member cannot read or mutate another workspace's source or evidence.
- Authenticated member can edit only approved ordinary metadata fields.
- Authenticated member cannot set `source_lifecycle_state = 'live_verified'`, backdate `last_record_seen_at`, or forge a successful run/evidence record.
- Stale evidence, failed evidence, evidence for another source/workspace, mismatched endpoint, and mismatched adapter version all fail promotion.
- Fresh matching trusted evidence permits the intended transition.
- Evidence rows cannot be updated or deleted by application roles.
- Replaying the same run idempotency key cannot fabricate or multiply verification evidence.
- Removing `TRUNCATE` from `anon` and `authenticated` is confirmed with privilege assertions.
- Workspace A and workspace B fixtures prove isolation in both positive and negative cases.

Run these as database tests against a disposable/staging database with role impersonation. A successful SQL parse or a dashboard count is not a substitute.

## Open implementation decisions

- Which existing Edge Function is the trusted fetcher for each source family?
- Where is adapter version/code revision stored today, and can it be tied to the actual deployed bundle?
- What freshness SLA applies per source family?
- How will permitted zero-result responses be distinguished from parser failures?
- Which existing app screens currently write the source registry, and which fields do they need?

These must be resolved from the repository and deployed Edge Function source before authoring the enforcement migration.

## Current verified facts and limits

- Database read-only inspection found no trigger on `public.sector_source_registry`.
- Existing source-run recorder is SECURITY DEFINER and accepts caller-provided status/count parameters after checking authenticated workspace membership.
- `anon` and `authenticated` currently have TRUNCATE on the source registry.
- No evidence ledger or enforcement trigger has been created by this task.
- No database writes, migration application, edge-function deployment, or production configuration changes were performed.

**Decision:** Do not label any source `live_verified` until the evidence writer, database guard, and negative/positive security tests are implemented and passed.