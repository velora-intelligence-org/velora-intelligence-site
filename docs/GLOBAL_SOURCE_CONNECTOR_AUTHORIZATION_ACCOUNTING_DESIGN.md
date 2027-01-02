# Global source connector: authorization and accounting design

Status: design baseline for implementation and independent review. This document does not authorize source requests, imports, cron changes, migrations, or deployment.

## Decision

The connector must treat `velora_global_source_intake` as a submission/workflow record, not as the authority to fetch or import. The canonical authority is the exact `sector_source_registry` row plus a separately reviewed, immutable binding between the intake record and registry row.

Do not infer that binding from matching names, URLs, a user-submitted `rights_status`, `automation_allowed`, or `permitted_actions`. These are not interchangeable authorization claims. CanadaBuys demonstrates why: its intake and registry display names differ even though both refer to the same publisher URL.

## Required identity model

Before implementing the connector, add a migration-backed binding relation with at least:

- `id`, `organization_id`, `intake_id`, `registry_id`;
- exact canonical intake URL and registry URL snapshots;
- exact source identity/version or immutable source fingerprint;
- binding status (`pending_review`, `approved`, `revoked`);
- approving actor, approval timestamp, evidence reference/digest, and revocation metadata;
- created/updated timestamps.

Required database invariants:

1. Unique active binding per intake row and per registry row; enforce tenant equality through composite foreign keys or equivalent constraints.
2. Intake and registry rows must belong to the same organization.
3. Approval must be an explicit owner/authorized-reviewer action with durable evidence; source-submitter fields cannot approve their own binding.
4. Any change to either source URL, identity, terms, or relevant scope invalidates the binding until re-approved. Do not silently follow renames or redirects.
5. Revocation is terminal for the current binding version. Re-approval creates a new auditable version.
6. No API role can create, approve, modify, or revoke bindings. Restrict mutation to a narrowly scoped owner workflow/RPC; service role may read approved bindings only.

Do not ship a heuristic fallback if the binding is absent or ambiguous.

## Authorization sequence (fail closed)

For each candidate, before network activity:

1. Load the intake row by exact primary key and organization. Check status is explicitly approved for testing, due time, non-running lease, no authentication requirement, and an adapter explicitly supported by this build.
2. Load exactly one approved binding by intake ID and organization. Verify immutable identity snapshots still equal the current intake and registry records.
3. Load exactly one registry row by the bound registry ID and same organization. Require enabled, healthy, supported public access mode, rights status that permits the requested operation, and a terms URL/rights evidence where policy requires it.
4. Derive the adapter's required field set from a versioned, code-owned adapter schema. Never let an intake-supplied `adapter_config.fields` expand the requested scope. Require every field in the exact registry `permitted_fields`.
5. Atomically reserve the source through `velora_reserve_source_ingestion` using the exact organization, registry source name/URL, and required field set. A reservation error, null result, mismatched registry ID, revoked binding, or stale source record blocks the fetch.
6. Claim a per-intake lease with compare-and-set. Persist the run's source registry ID, intake ID, binding ID/version, adapter version, requested field scope, and lease token before fetching.
7. Re-read binding, intake, registry, rights, and lease immediately before the request. No redirect is followed. Any redirect requires manual review and a new explicit binding/authorization.
8. Fetch only via `fetchPinnedHttps`; enforce fixed HTTPS, DNS A/AAAA validation and TCP pinning, TLS hostname verification, response byte cap, header cap, total timeout, content-type allowlist, and bounded body parsing. Never use ordinary `fetch()` for publisher requests.

The connector may discover and stage candidates only. Every imported record starts with eligibility/current-status unverified and source_verified false unless a separate approved record-level verifier supplies evidence. Source reachability, feed presence, and parse success are not proof that an opportunity is open, eligible, genuine, or submit-ready.

## Accounting and lease lifecycle

Use `sector_source_runs` as the canonical importer audit ledger; do not create parallel success truth in `velora_source_connector_runs`.

- Insert a `running` run before external activity with a cryptographically random lease token, registry ID, importer key/version, trigger, and immutable identity/scope metadata. Check the insert error and returned row.
- Heartbeat before/after network activity and before every write batch using `velora_heartbeat_source_run`. Require both no RPC error and a literal `true`.
- Revalidate authorization and lease before each batch. Bound batch size, total candidate count, and total writes.
- Use idempotent tenant-scoped upserts with a stable source identity + publisher record ID. Check every database error and returned row count. Distinguish inserted, duplicate, rejected, and failed counts.
- Finalize only with `velora_finalize_source_run`, exact run ID + lease token, and checked result. Allowed terminal states are `succeeded`, `partial`, or `failed`. A false result or RPC error is a persistence failure, not success.
- Update intake/registry health and next-check state only through a checked compare-and-set or one reviewed atomic finalization RPC that binds the exact intake lease, registry, binding version, and source-run ID. A best-effort independent update is not acceptable.
- If lease ownership is lost, stop all writes immediately. A stale-run reconciler's terminal marker cannot be overwritten or retried automatically.
- On any failure, preserve the original error classification, write bounded redacted diagnostics, attempt one lease-checked terminal failure record, and surface a distinct accounting failure if finalization also fails. Never log secrets, raw publisher bodies, personal data, or unbounded error payloads.
- Never increment `last_success_at` or reset failure counters unless the run's source writes and terminal ledger finalization both succeeded.

## State and outcome semantics

Keep these separate:

- `approved_for_testing`: owner-approved for a bounded adapter test, not blanket authorization for all future data/fields.
- `running`: a live, lease-owned attempt.
- `connected`: only after a successful, accounted run within the approved scope.
- `degraded`, `rate_limited`, `auth_required`, `redirect_requires_review`, `blocked`, `failed`: never count as successful ingestion.
- `source_verified`: false for connector imports; only a separate evidence-backed verifier may change it.
- `current_status_verification`: unverified until a source-specific record-level method proves status.
- `eligibility_status`: unknown until independently assessed.

HTTP 200, a successful parse, zero rows, or a successful dry run must never set `connected` or `last_success_at`.

## Adapter and parser constraints

Initial implementation scope is deliberately narrow:

- RSS/Atom and JSON only when the exact adapter version and field mapping are code-reviewed and the source registry permits every field.
- No generic URL, host, method, arbitrary JSON path, or arbitrary HTTP header supplied by an intake submitter.
- Reject unsupported encodings, oversized bodies, malformed XML/JSON, invalid URLs, non-HTTPS links, credentials in URLs, and cross-host item links unless a separate link policy explicitly allows them.
- Parse untrusted content as data only. Do not execute HTML, scripts, templates, instructions, or remote schemas.
- Do not auto-submit, negotiate, send outreach, sign, pay, or make legal declarations.

## Isolated verification required before review

The implementation PR must include deterministic offline tests for:

1. No binding, multiple bindings, wrong tenant, wrong registry ID, changed URL, changed terms, revoked binding, and stale binding version.
2. Intake says permitted while registry denies; registry permits while binding is absent; disabled/unhealthy registry; field outside permitted scope; unsupported adapter; auth-required/manual-only/restricted source.
3. Reservation RPC error/null/wrong ID; claim race; lease expiry/loss; heartbeat false/error; stale reconciliation; finalizer false/error.
4. Intake update and run insert failures; opportunity upsert failure; partial batch failure; retry/idempotency; duplicate publisher IDs across tenants/sources.
5. DNS private/mixed A+AAAA answers, rebinding attempt, IP literal, TLS identity mismatch, redirect, malformed headers, oversized headers/body/chunks, compressed body, slow DNS/connect/TLS/read, and cancellation.
6. Parser adversarial fixtures (malformed XML, nested/oversized fields, duplicate IDs, invalid dates/URLs, script payloads, invalid UTF-8).
7. Assert that every denied/stale/revoked case makes zero network calls and zero opportunity writes.
8. Assert imported records remain unverified and that no routine live publisher request occurs in tests.

Run the existing Node/Deno source validation and a disposable PostgreSQL 17.12 integration suite with the exact migration chain, roles, grants, triggers, and RPC definitions. Do not use production SQL as the test database and do not replay migrations in production to make tests pass.

## Release gates

- Implementation and tests on a current-main branch.
- CI green on the exact PR head.
- Independent review by `velora-security-reviewers` covering SSRF/DNS pinning, binding authorization, tenant isolation, lease/race handling, accounting atomicity, parser limits, logging, and migration/RPC ACLs.
- Review all findings and land only after required changes and CI reruns.
- Production schema convergence, backup/restore evidence, rollback rehearsal, source-by-source owner approval, and explicit deployment authorization are separate mandatory gates.

Until all gates pass, keep the production global connector and cron unchanged, do not fetch sources, do not activate workers, and do not claim global-source coverage.
