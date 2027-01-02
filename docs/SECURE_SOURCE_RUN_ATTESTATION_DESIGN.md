# Secure source-run attestation: current-main design

**Status:** design proposal only. This document does not implement, provision, or enable source attestation.

## Current trust boundary

The current source-run ledger is operational telemetry. TED and World Bank importers create run rows through the shared Supabase service-role client, then use lease-token heartbeat and compare-and-set finalization RPCs. Those controls protect row ownership and stale-worker reconciliation, but a shared service-role credential does not independently identify the importer that executed a run. A successful ledger row must therefore not be represented as cryptographic proof of source execution.

The legacy authenticated recorder has been revoked. Do not restore it or treat member-authenticated claims as importer attestations.

## Security goals

1. Bind each attestation to one immutable run identity, organization, registered source, importer identity, adapter version, trigger type, and idempotency key.
2. Bind the signed statement to the exact terminal status, all counters, bounded result digest, start/completion timestamps, and a unique nonce.
3. Authenticate an importer using a credential scoped to that importer—not a shared service-role key—and verify the signature inside a narrowly privileged database function.
4. Make successful finalization atomic: signature verification, nonce consumption, run ownership/status check, and transition to terminal state must commit or roll back together.
5. Reject replay, cross-organization substitution, source/importer substitution, altered counts, altered timestamps, revoked keys, expired keys, and a second terminal transition.
6. Preserve existing telemetry for diagnostics without upgrading historical telemetry into attested evidence.

## Proposed data model

Use a private schema, not public tables, for:
- issuer registry: immutable issuer ID, organization scope, source-registry scope, importer key, allowed adapter versions, activation/revocation metadata;
- signing-key metadata: opaque key ID, issuer ID, algorithm identifier, validity interval, revocation timestamp, and rotation lineage;
- consumed nonce ledger: issuer ID, nonce, run ID, digest, and consumption timestamp, with a uniqueness constraint preventing replay;
- append-only attestation records: exact canonical statement digest, issuer/key IDs, signature, verification timestamp, and run ID.

The signing secret or private key must never be stored in a migration, repository, SQL fixture, browser, or ordinary application table. Provision it out-of-band into a managed secret store. Database migrations may create metadata and verifier functions, but must not create a usable key or silently activate an issuer.

Do not use `current_user`, `auth.role() = 'service_role'`, a caller-supplied issuer name, or an unsigned HTTP header as proof of real-world importer identity. Those identify a database/API execution context, not the independently authorized importer.

## Signing protocol

Use a vetted, deterministic canonical encoding and a standard cryptographic signature scheme supported by the deployment runtime. Avoid inventing custom serialization or signing formats. The signed statement must include a protocol version and domain-separation label, and cover at least:

- issuer ID and key ID;
- organization ID and source-registry ID;
- run ID, importer ID, adapter version, trigger type, and idempotency key;
- terminal status and fetched/candidate/inserted/duplicate/rejected/error counts;
- bounded result-summary digest (not caller-controlled arbitrary JSON as the authority);
- started-at and completed-at timestamps;
- nonce and issued-at timestamp.

The verifier must enforce key validity/revocation, allowed issuer/source/importer scope, timestamp skew/expiry, nonce uniqueness, run lease ownership, and exact equality with the server-recorded run context. Use constant-time signature comparison where applicable. Prefer asymmetric signatures if the database/runtime can verify them safely without holding issuer signing secrets; otherwise document and review the HMAC secret custody and blast radius.

## Atomic finalization contract

A new narrowly scoped finalizer should:
1. authenticate the caller as an authorized attestation-verification service using a dedicated credential/role, not the broad shared importer service role;
2. lock the exact running row and verify lease ownership;
3. validate issuer/key state and signature over the canonical statement;
4. insert the nonce and immutable attestation record under uniqueness constraints;
5. update the run to terminal state with the exact signed counters/digest;
6. reject any already-terminal, reconciled, revoked, expired, replayed, or mismatched run.

All steps must occur in one transaction. A failed check must leave no nonce, attestation, or terminal update behind. Do not provide a function that lets an issuer mint its own trusted key, self-activate, or rewrite its own authorization scope.

## Migration and compatibility requirements

- Build a complete forward-only migration chain on current `main`; do not cherry-pick the stale stacked PR #121/#122/#142 branches.
- Support clean installation and upgrade from the currently recorded production migration baseline.
- Preserve the current telemetry-only behavior until every attestation prerequisite is installed and independently tested.
- Do not backfill old telemetry as attested evidence.
- Keep key material out-of-band; document operator provisioning, rotation overlap, revocation, emergency disable, and recovery.
- Keep existing heartbeat and stale-run reconciliation protections. A reconciled run can never be attested later by its former worker.
- Ensure the attestation and terminal state cannot disagree after transaction failure or retry.

## Required verification before implementation can be approved

1. PostgreSQL 17 integration tests apply the actual migration chain to an empty database and to a representative upgrade fixture.
2. Positive test: one authorized issuer signs and finalizes one exact run.
3. Negative tests: forged signature, wrong key, revoked/expired key, wrong organization, wrong source, wrong importer, wrong adapter version, altered status/counts/digest/timestamps, invalid lease, stale-reconciled run, duplicate nonce, duplicate finalization, and cross-run replay.
4. Transaction tests prove failed verification leaves no nonce or attestation record and does not mutate the run.
5. Privilege tests enumerate every function/table grant for anon, authenticated, service_role, and the dedicated verifier role; no issuer can provision or activate itself.
6. Rotation tests prove bounded overlap, old-key revocation, and rejection after revocation.
7. Importer tests prove only the intended issuer signs and that errors in finalization are surfaced without claiming success.
8. Independent security review examines key custody, canonicalization, cryptographic implementation, privilege boundaries, replay prevention, and operational recovery.

## Explicit non-goals

This design does not authorize production migrations, key provisioning, secret rotation, importer activation, scheduler changes, provider submissions, or any claim that existing source-run rows are verified. It does not establish that a source is currently open, that an opportunity is eligible, or that a provider authorized automated access.

## Pre-implementation architecture decision: verifier boundary

**Decision status:** unresolved pending an isolated PostgreSQL 17 proof and independent security review. Do not implement an assumption that PostgreSQL `pgcrypto` can verify the selected asymmetric signature algorithm. Extension availability and supported verification primitives must be demonstrated on the exact hosted PostgreSQL runtime before choosing a database-native verifier.

### Preferred candidate: isolated verifier service plus dedicated database login

A dedicated attestation-verifier Edge Function would:

1. Load the issuer's public-key metadata and scope from the private registry using a read-only path.
2. Verify the signed, deterministic statement using a standard runtime cryptographic API (candidate: Ed25519 via WebCrypto, subject to a Deno/Supabase runtime compatibility test).
3. Connect to PostgreSQL using a dedicated, least-privilege database login credential that is provisioned out-of-band and is unavailable to the TED/World Bank importer functions and ordinary service-role callers.
4. Invoke one finalization function. That function locks the exact run, rechecks issuer/key activation and scope, lease ownership, current run context, and exact signed fields; inserts the nonce and immutable attestation; and transitions the run to terminal state in one transaction.

The database must grant finalization only to the dedicated verifier login role. It must explicitly revoke execution from `anon`, `authenticated`, and the shared `service_role`; importer functions must not possess the verifier database credential. The dedicated login role must have no direct table write privileges and must be limited to the narrowly scoped finalizer. The function must verify the caller identity with a role check that cannot be satisfied by a caller-controlled `SET ROLE` path.

This separates cryptographic signature verification from the database transaction. Atomicity is preserved for nonce consumption, attestation persistence, run-state comparison, and terminal finalization; the finalizer trusts the verifier only because the database credential is isolated and uniquely held by the verifier service. Key activation/revocation and exact run fields are rechecked inside the transaction to close time-of-check/time-of-use gaps. If the isolated credential cannot be securely provisioned and restricted, this candidate is rejected.

### Alternative: database-native signature verification

A database-native verifier may be preferred only if the exact hosted PostgreSQL runtime has a supported, maintained cryptographic primitive for the selected signature scheme, with a narrow security-definer wrapper and no issuer private key in the database. Prove extension availability, function semantics, key parsing, constant-time behavior where relevant, and privilege isolation in CI and staging. Do not assume an extension is installed merely because it exists in upstream PostgreSQL documentation.

### Required proof before implementation

- Demonstrate that importer-held shared service-role credentials cannot invoke the finalizer, directly mutate attestation tables, or assume the dedicated verifier role.
- Demonstrate that the dedicated verifier credential is absent from importer function configuration and unavailable to ordinary application clients.
- Prove that a forged statement, revoked key, wrong source/importer/org, altered run field, expired timestamp, invalid lease, duplicate nonce, and concurrent finalization are rejected.
- Prove that failure leaves no nonce/attestation row and does not change terminal status; success creates exactly one attestation and one terminal transition.
- Test verifier outage, database outage, key rotation overlap, emergency revocation, and credential rotation/recovery.
- Enumerate all role memberships, table privileges, function EXECUTE grants, default privileges, and SECURITY DEFINER search paths on a clean install and upgrade fixture.
- Verify the hosted Deno runtime's chosen signature API against known-good and known-bad test vectors before using it in production code.

No key, login credential, secret, role membership, or production object is created by this design note. No historical telemetry is promoted to attested evidence.
