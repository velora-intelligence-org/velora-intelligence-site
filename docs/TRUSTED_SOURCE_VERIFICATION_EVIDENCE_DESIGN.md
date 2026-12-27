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

## Run-bound cryptographic attestation contract (PR #106 follow-up)

**Status:** implementation requirement; not yet implemented. The current digest-only writer and both current finalizers do not satisfy this contract.

### Threat model and trust boundaries

The Supabase `service_role` JWT is a shared database credential, not an importer identity. A function wrapper that authenticates an Edge Function invocation does not change the identity presented by a database call made with the shared service-role client. Therefore, a database check for `request.jwt.claim.role = 'service_role'` is necessary for API-role restriction but is not proof that TED or World Bank importer code produced the evidence.

The signing key must be independent of the Supabase service-role key, scheduler secret, user credentials, and every value committed to source control. It must be provisioned independently into (a) the approved importer Edge Function secret configuration and (b) a private database verification-key store through a privileged out-of-band administrative path. Neither value may be readable by `anon`, `authenticated`, or `service_role`. Do not put the database verification key in Supabase Vault while the live privilege audit shows `service_role` can read `vault.decrypted_secrets`.

### Signed manifest fields

One immutable manifest is created for each successful fetch. It must bind:

- protocol version and key ID;
- organization UUID, source registry UUID, and exact `sector_source_runs.id`;
- importer key and source name;
- exact official request endpoint and immutable adapter revision;
- response SHA-256 digest computed over the bytes actually received;
- fetch start and completion Unix timestamps in milliseconds;
- HTTP status and measured fetched, parsed, candidate, inserted, duplicate, rejected, and error counts;
- a unique nonce / run-scoped idempotency value.

The database must compare every identity field to the locked, currently-running run and trusted registry row. Counts and timestamps are evidence, not caller-authorized state changes: validate non-negative bounds, ordering, plausible duration, completion freshness, and consistency with the run's recorded values. The database must never accept a source ID, endpoint, adapter, or organization supplied by the caller without comparing it to the locked rows.

### Canonical signing format

Avoid signing arbitrary JSON serialization. Define a versioned, fixed-order, UTF-8 canonical message with a domain-separation prefix such as `VELORA-SOURCE-RUN-ATTESTATION-V1\n`. Encode every field in a documented fixed order as a decimal UTF-8 byte-length, colon, then its UTF-8 bytes, followed by a newline. Integers use base-10 without leading zeroes (zero is `0`); UUIDs and SHA-256 digests use lowercase canonical text; endpoint and source strings use exact registry values; timestamps are integer Unix milliseconds. The TypeScript and SQL implementations must share golden test vectors, including non-ASCII source text, empty optional values (represented as zero-length fields), and boundary counts. The V1 field order after `httpStatus` is fixed as `fetchedCount`, `parsedCount`, `candidateCount`, `insertedCount`, `duplicateCount`, `rejectedCount`, and `errorCount`, followed by `nonce`. Each count is a non-negative safe integer measured by the trusted importer; do not substitute a caller-supplied aggregate `recordCount`. Sign the resulting bytes with HMAC-SHA-256 and compare signatures in constant time where the runtime supports it. Reject unknown protocol versions and key IDs.

### Database verification and evidence write

Use a dedicated private key table with a narrow schema (key ID, verification key bytes, enabled flag, creation/retirement timestamps). Revoke all table privileges from PUBLIC, `anon`, `authenticated`, and `service_role`; ensure the schema is not exposed through PostgREST. Only a tightly owned SECURITY DEFINER verifier may read key bytes. The verifier accepts the canonical manifest fields and signature and returns only a boolean / generic rejection; it must not return key material, create signatures, or act as a signing oracle.

The evidence-writer RPC must:
1. require the service-role API role as a coarse access gate;
2. lock the exact run and registry rows and prove the run is still `running`;
3. compare organization, source, importer, endpoint, adapter and source permission state to those rows;
4. reconstruct the canonical message inside the database and verify HMAC using the private key table;
5. validate response digest format, count bounds, timestamp ordering/freshness, nonce uniqueness and exact run binding;
6. append one immutable evidence row linked by a non-null foreign key to that exact run; and
7. return only the evidence row ID and a generic result.

The evidence table must be append-only for application roles. Add a unique constraint preventing more than one accepted attestation per run and protocol/key identity as appropriate. Do not grant `service_role` direct INSERT/UPDATE/DELETE on the evidence table or direct access to key bytes.

### Finalizer requirements

Both TED and World Bank finalizers must, in the same transaction that changes health/cursor/provenance/run status:
- lock and validate the exact running run;
- require an accepted evidence row for that exact run, source registry row, organization, importer, endpoint and adapter revision;
- re-check that the evidence is fresh and has not been consumed by a different run;
- reject any caller-provided counts or World Bank notice tuples that conflict with the signed manifest;
- derive provenance decisions from the signed manifest's verified record evidence, not an arbitrary caller-provided list of notice IDs; and
- preserve idempotent retry behavior only for the exact same run and attestation.

A finalizer must not set registry health to healthy, advance a TED cursor, mark World Bank opportunities source-verified, or mark a run succeeded if any attestation check fails. Rejection must roll back all side effects.

### Required security tests and rollout gates

Add shared TypeScript/SQL golden vectors and tests for: valid signature; one-byte tampering; unknown key ID; disabled/retired key; wrong organization, registry ID, run ID, importer, endpoint, adapter or protocol; invalid digest; negative/overflow counts; stale/future timestamps; duplicate nonce; replay to another run; evidence write after run leaves running state; duplicate attestation; fabricated World Bank notice tuple; caller-supplied count mismatch; and rollback of health, cursor, opportunity provenance and run status on rejection.

Assert with effective privilege checks that API roles cannot read or mutate the key/evidence tables and cannot invoke any signing operation. Confirm that `service_role` cannot SELECT the private key table. Include migration ordering and all migrations in the isolated PostgreSQL fixture. Keep the existing fail-closed revocation in force until both importers, verifier, evidence writer, finalizers and tests are deployed as one compatible release.

**Provisioning gate:** code and tests may be merged only after independent review. Before any runtime deployment, provision the same high-entropy key material independently through approved secret-management paths, record the key ID (never the secret) in the deployment checklist, verify both sides with a non-production golden-vector check, and document rotation/revocation. If either side is not provisioned, both importers must fail closed and no finalizer may promote source health or provenance. No production secret or migration is created by this documentation change.

## Canonical V1 byte-format clarification (26 December 2026)

The executable TypeScript canonical encoder and its tests must use an actual LF byte (0x0A), not the two literal characters backslash and `n`, after the domain label and after every length-prefixed field. Each field is encoded as decimal UTF-8 byte length, colon, UTF-8 bytes, then LF. The implementation review found the helper had encoded the domain suffix as literal backslash-`n` and omitted the per-field LF required by this design. The follow-up patch corrects both and updates the test assertion. SQL verification must reproduce this exact byte sequence; cross-language golden vectors remain a required gate before any DB verifier is enabled.

### Initial independent V1 golden vector

The Deno test suite now pins one independent HMAC-SHA-256 vector using the test-only 32-byte key `11` repeated 32 times and the manifest fixture in `supabase/tests/source_run_attestation_test.ts`, with `sourceName = "TED — procurement"` and the seven measured counters set to `21, 20, 18, 12, 3, 2, 1`. The expected canonical message is 437 bytes and the expected lowercase signature is:

```text
d70ced72a57a5acd7abfd24357b81b7d26391545147c8e32ea2eee80d8e01b20
```

This is a TypeScript-versus-independent-reference regression vector, not a SQL parity test and not a production credential. The SQL verifier must consume the same fixture and expected signature before the database implementation can be accepted.



### Exact HTTP response-byte digest contract (26 December 2026)

Before signing a source-run manifest, hash the response bytes actually received, not parsed objects or JSON re-serialization. A single-page response uses SHA-256 directly over the Uint8Array obtained from Response.arrayBuffer(). For multi-page importers such as TED, use the ordered framing below and SHA-256 the complete framed byte stream:

```text
VELORA-SOURCE-RESPONSE-PAGES-V1 LF
<page-count>: LF
<byte-length>:<raw page bytes> LF
<byte-length>:<raw page bytes> LF
...
```

The page count and each byte length are canonical base-10 integers without leading zeroes. Pages are included in request order. This framing is not JSON and must not be decoded/re-encoded before hashing. The shared TypeScript helper and independent golden tests define this byte-level primitive. The current PR #106 integration now captures `Response.arrayBuffer()` bytes in both scheduled importers before parsing: TED hashes the ordered pages with `sha256ResponsePages`, and World Bank hashes its raw response with `sha256ResponseBytes`. Exact-head CI includes regression checks that capture precedes parsing and that non-success HTTP responses are rejected. This completes only the response-digest primitive. The importers still call the legacy digest-only evidence RPC, which is intentionally revoked by the fail-closed migration; HMAC manifest signing, measured signed counters, private database key verification, run-bound immutable evidence, and finalizer enforcement remain outstanding.
