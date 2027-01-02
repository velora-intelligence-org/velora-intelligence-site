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
