# Source-run cryptographic attestation: protocol and release design

**Status:** design specification only; not an implementation or production authorization.  
**Scope:** TED and World Bank procurement importer source-run integrity.  
**Security posture:** fail closed until every gate in this document is implemented and independently tested.

## Why this exists

The current source-run lease token and compare-and-set finalizer establish concurrency ownership for a run. They do not establish which importer produced the result: both importers currently use the shared Supabase `service_role` credential. A database role or a caller-supplied `importer_key` is not proof of workload identity. The attestation protocol must add a separate cryptographic identity and a database-enforced finalization boundary without allowing the shared importer credential to mint trusted attestations.

## Trust boundaries

1. **Importer workload:** retrieves and validates source data and builds a deterministic run statement. It has no database credential or key capable of creating a trusted attestation.
2. **Isolated signing authority:** signs only for a registered importer identity after authenticating that workload through an out-of-band workload identity mechanism. The signing private key is not stored in the repository, SQL migration, shared Supabase project secrets, or importer runtime environment. Signing authority access is separately revocable and audited.
3. **Verifier Edge Function:** accepts a bounded attestation envelope, loads the issuer public-key metadata from the trusted registry, verifies the signature using Ed25519 WebCrypto, enforces key validity and scope, and invokes the database finalizer through a dedicated verifier database login. It must not use the shared `service_role` credential for finalization.
4. **Database finalizer:** a narrow `SECURITY DEFINER` transaction callable only by the dedicated verifier database principal. It independently locks and rechecks the run, source registry, issuer/key status and scope, lease ownership, signed claims, expiry, and nonce uniqueness before inserting the immutable attestation and changing the run's terminal state atomically.
5. **Importers/shared API roles:** cannot read signing private keys, impersonate the verifier login, execute the finalizer, write attestation rows, change issuer/key trust metadata, or set the verifier session identity.

A database credential embedded in a Supabase Edge Function is not automatically isolated merely because it is stored as an environment variable. Before implementation, prove the deployment platform's secret isolation and connection identity behavior. If every Edge Function can read the same project-wide secret namespace, use a separately hosted verifier/signing boundary rather than placing the verifier credential in that namespace.

## Signed statement format

Use RFC 8785 JSON Canonicalization Scheme (JCS), with a pinned and reviewed implementation and published conformance vectors. Do not use plain `JSON.stringify` as a canonicalization contract. Reject duplicate JSON member names, non-finite numbers, unsupported values, unexpected fields, and oversized envelopes before verification.

The verifier must validate the original UTF-8 envelope bytes before converting them into an ordinary JavaScript object. A post-parse duplicate check is insufficient: ECMAScript `JSON.parse` collapses repeated names (typically retaining the last value), so the evidence is already lost. Duplicate detection must compare decoded member names, not raw token spellings; for example, `"role"` and `"\\u0072ole"` are the same member name and must be rejected when they occur in one object. Apply this recursively at every object depth.

The raw-input gate must also reject invalid UTF-8, unpaired surrogate escapes, non-JSON extensions, trailing non-whitespace data after the single JSON value, excessive byte length, and excessive nesting. Only after this gate succeeds may the verifier construct the strict JSON/I-JSON value, validate the exact versioned claim schema (including rejecting unknown fields), canonicalize it with JCS, and verify the Ed25519 signature. The same validated value must be used for authorization and finalization; do not parse the same bytes independently through different parsers at different trust boundaries.

The versioned statement has exactly these claims:

- `protocol`: fixed value `velora.source-run-attestation.v1`
- `issuer_id`: immutable registered workload issuer UUID
- `key_id`: immutable Ed25519 public-key identifier
- `organization_id`: organization owning the source run
- `source_registry_id`: exact source registry row
- `source_name`: exact registered source name
- `importer_key`: exact registered importer identity
- `run_id`: exact `sector_source_runs.id`
- `lease_token`: exact active run lease token
- `terminal_status`: one of `succeeded`, `partial`, `failed`
- `counts`: exact non-negative fetched, candidate, inserted, duplicate, rejected, and error counts
- `result_digest`: lowercase SHA-256 digest of the canonical, bounded result summary/evidence manifest
- `issued_at` and `expires_at`: UTC RFC 3339 timestamps, with a short maximum validity window
- `nonce`: cryptographically random UUID, unique per signed statement

The signature is Ed25519 over the UTF-8 bytes of the JCS-encoded statement. The envelope contains only the statement and base64url signature. The lease token is a run secret and must never appear in logs, telemetry, client responses, or analytics.

The result digest must bind the exact counts and a deterministic evidence manifest. It must not claim that upstream source content is authentic merely because the importer signed it; it proves which registered workload attested to which captured result. Source provenance and source-rights preflight remain separate checks.

## Trusted issuer/key registry

The implementation migration must create a private registry with immutable issuer identity and scoped key records. At minimum, key metadata includes issuer ID, key ID, 32-byte Ed25519 public key, permitted importer key, permitted source registry IDs/source names, permitted organization scope, activation time, optional expiry, revocation time/reason, and audit timestamps.

- Private keys are never stored in PostgreSQL.
- Key registration, rotation, and revocation are controlled out-of-band by an authorized operator process and audited.
- No client, importer, `service_role`, or general application role may insert/update/delete trusted key records.
- The verifier may read only the minimum active public metadata needed to verify; it cannot administer keys.
- The finalizer re-reads and validates the issuer/key metadata under transaction lock or equivalent race-safe conditions. A key revoked between edge verification and finalization must be rejected.
- Key IDs are never reused. Revocation is immediate for new finalizations; historical attestations remain immutable.

## Database finalizer invariants

The migration must create a dedicated verifier principal as `NOLOGIN` by default, and a separate non-login owner for the narrowly scoped finalizer. Provisioning the actual LOGIN credential is out-of-band and must not be part of a migration, repository, CI log, or shared importer configuration.

The verifier principal receives only the exact public metadata read access required by the verifier and EXECUTE on the one finalizer function. It receives no direct table DML, no schema CREATE, no ownership, no role membership that permits `SET ROLE`, and no ability to assume the finalizer owner. The finalizer must check the actual database session principal (not `auth.role()`, a request header, JWT claim, or caller argument).

Inside one transaction, the finalizer must:

1. Assert the exact dedicated verifier database principal.
2. Lock the referenced source-run row and source registry row.
3. Re-read the active issuer and key, checking issuer/key status, key validity window, permitted importer/source/organization scope, and revocation.
4. Require the exact run to remain `running`, with matching organization, source registry, source name, importer key, and lease token; reject reconciled/stale runs.
5. Validate issue/expiry bounds, protocol version, terminal status, counts, digest, and signed claims against current database state and supplied result manifest.
6. Insert a unique nonce and immutable attestation row with the exact statement digest, key ID, signature, and verification metadata.
7. Transition the source-run row to the signed terminal status and exact counters/result summary using compare-and-set conditions.
8. Commit both writes or neither. Duplicate nonce, duplicate run attestation, lost lease, changed key status, or any failed invariant must abort the entire transaction.

The function must use a fixed safe `search_path`, schema-qualified objects, no dynamic SQL, bounded inputs, and an explicit owner. Revoke EXECUTE from PUBLIC, `anon`, `authenticated`, and `service_role`; grant only to the dedicated verifier principal. Audit default privileges and all inherited role memberships.

## Required negative and concurrency tests

Run in disposable PostgreSQL 17 and the exact Deno/Supabase Edge runtime selected for deployment. No production database or live provider calls.

- Forged signature, altered message, altered signature, malformed base64url, duplicate JSON keys, non-canonical statement, unknown protocol version.
- Revoked, expired, not-yet-valid, wrong-issuer, wrong-key, wrong-source, wrong-importer, wrong-organization, and out-of-scope key.
- Altered run ID, source registry, source name, importer key, lease token, status, counters, result digest, issued/expiry timestamps.
- Expired envelope, excessive validity window, clock-skew boundary, missing/duplicate nonce.
- Run already terminal, stale-reconciled run, lost/changed lease, source registry disabled/changed, key revoked between signature verification and finalization.
- Concurrent finalizers for one run; concurrent reuse of one nonce across runs; exactly one successful terminal transition.
- Injected failure after nonce insert and before run transition; transaction must leave neither row changed.
- Successful finalization produces exactly one immutable attestation and one terminal run transition with matching claims.
- Verifier database outage, signing authority outage, key rotation/revocation, credential rotation/recovery, and audit logging without secret leakage.
- ACL enumeration proving shared `service_role`, `anon`, `authenticated`, PUBLIC, importers, and ordinary application logins cannot execute the finalizer or mutate attestation/key tables.
- Deno RFC 8032 known-answer vectors and RFC 8785 JCS conformance vectors. Pin the exact runtime version and separately prove compatibility with the deployed Supabase Edge runtime; CI's floating `v2.x` alone is insufficient.

## Rollout and release gates

1. Complete this protocol design and obtain independent security review.
2. Implement schema, narrow finalizer, isolated verifier/signing boundary, JCS/Ed25519 code, audit logging, and disposable PG17/Deno tests on a fresh branch from current `main`.
3. Prove workload identity and secret isolation end to end. If this cannot be proven in Supabase's shared function environment, keep signing/verifier services outside that environment.
4. Obtain independent security approval and pass all applicable exact-head CI.
5. Build a production release manifest with exact migration/function bundle hashes, backups, rollback plan, and a read-only preflight.
6. Obtain explicit production authorization before any migration, credential provisioning, function deployment, importer change, or activation.

Until all gates pass, existing source-run records remain lease/concurrency telemetry only. They must not be represented as cryptographically attested or as proof of importer identity. No migration, credential, secret, function deployment, importer activation, or production write is authorized by this document.
