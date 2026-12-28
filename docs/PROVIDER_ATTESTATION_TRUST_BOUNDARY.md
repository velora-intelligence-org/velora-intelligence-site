# Provider attestation trust boundary

Status: design proposal only. This document does not authorize a migration, credential provisioning, function deployment, queue activation, or application submission.

## Decision

Do not treat a JSON claim written by `service_role` as independently verified provider permission. PR #148's latest migration now rejects writes by `anon`, `authenticated`, and `service_role`, including service-role writes made with BYPASSRLS. That is an important correction to the earlier revision. The remaining problem is that no independently verified issuer currently exists to produce legitimate attestations; the application remains fail-closed until one is implemented.

Provider permission and adapter-test results must be issued by a narrowly scoped verifier identity that is distinct from ordinary application Edge Functions and from the browser/client. The database must enforce that distinction, not merely rely on a caller-supplied `verified=true` field or descriptive JSON.

## Proposed minimum architecture

1. **Evidence intake is untrusted.** Browser input, owner-entered URLs, scraped listing text, and arbitrary HTTPS links are candidate evidence only. They must never directly set route, adapter, or provider-permission attestations.
2. **Provider-specific verification is fail-closed.** A verifier may issue permission only from an official provider API/permission response or an explicit, attributable vendor authorization. If official terms are ambiguous, prohibit automation, or do not cover the exact operation, status remains `unverified`. A terms URL plus a free-text clause is not proof.
3. **Adapter tests are separate attestations.** Record the adapter implementation/version, provider key, exact normalized application URL, test fixture/result, test-run ID, test time, and evidence digest. A generic successful HTTP request is not an adapter test.
4. **Use a distinct database principal.** PR #148 now defines `velora_provider_attestor` as `NOLOGIN NOSUPERUSER NOBYPASSRLS`, with narrow column-level grants and RLS policies. It does not create a login, secret, membership, runtime, or credential. A separately reviewed staging issuer login/runtime must not be assumable by `service_role`, `authenticator`, ordinary Edge Functions, or browser clients. Do not use a `SECURITY DEFINER` wrapper that silently turns every service-role caller into the trusted issuer.
5. **Protect the database boundary.** PR #148 now implements a fail-closed trigger that permits only `current_user = 'velora_provider_attestor'` to update provider-attestation columns; unrelated custom roles, `anon`, `authenticated`, and `service_role` are rejected. The trigger also prevents the issuer from changing non-attestation application fields. The migration creates the issuer role only as locked NOLOGIN/NOSUPERUSER/NOBYPASSRLS and does not provision credentials. The issuer must still validate required fields, exact provider/URL binding, evidence hashes, issuer identity, issued-at/expiry bounds, and immutable record identity.
6. **Append-only revocation.** Do not edit an issued attestation in place. Add a separately authorized revocation event with actor, reason, timestamp, and evidence reference. Claim functions must reject expired or revoked attestations and re-check exact provider, URL, application owner, and current-open source status at claim time.
7. **No blanket permission inference.** Greenhouse, Lever, Workday, Ashby, SuccessFactors, and generic forms are separate provider identities. Do not infer that one provider's terms, test, or approval covers another provider or a different endpoint.

## Database record requirements

An issued attestation should bind, at minimum:

- immutable attestation ID and subject application/case ID;
- workspace and personal record owner;
- provider key and canonical provider identity;
- exact normalized HTTPS route (including relevant path; no credential-bearing URL);
- attestation type (`route`, `adapter_test`, or `automation_permission`);
- official evidence URL, publisher identity, retrieval timestamp, content digest, and precise evidence locator/clause;
- explicit permission basis and operation scope;
- adapter version and test-run reference where applicable;
- issuer principal/key ID, issued-at, expiry, and revocation state.

Store source evidence separately from derived assertions. Never expose private application documents or provider credentials in the attestation record.

## Required regression tests before implementation is eligible for review

- authenticated owner and workspace member cannot mint, rewrite, or revoke attestations;
- `service_role` cannot directly insert/update/delete protected attestations or protected application columns;
- only the dedicated attestor role can issue a new attestation, and it cannot change ownership, CV links, tailored content, queue state, or submission outcomes;
- attestation for one application cannot be replayed onto another application, workspace, owner, provider, or URL;
- provider mismatch, URL mismatch, ambiguous terms, unsupported provider, stale/future evidence, expired permission, revoked permission, and failed adapter tests all fail closed;
- issuance is idempotent and append-only; revocation is audited and immediately blocks future claims;
- queue claim revalidates the exact current attestation and source-open status inside the claim transaction;
- service-role and authenticated test cases attempt the same forged payloads and prove rejection (not merely client-side hiding);
- independent security review examines credential custody, role grants, migration rollback, and secret rotation.

## Staging and release sequence

1. Review the provider-specific evidence model and approve the initial supported provider set.
2. Provision the dedicated database principal and its credential in staging only; verify it is not assumable by `service_role`.
3. Apply the migration to a disposable/staging database and test both allowed issuer writes and rejected service-role writes.
4. Deploy the issuer only to staging with least-privilege credential access; verify evidence provenance and revocation end to end.
5. Re-run application claim tests against real, independently sourced provider evidence. Synthetic fixtures remain test-only and cannot be promoted.
6. Obtain independent security review and a rollback plan before production consideration.

## Current verified gap — updated 28 December 2026

PR #148's current implementation now has an explicit fail-closed identity boundary: only `current_user = 'velora_provider_attestor'` may update provider-attestation columns. All other identities, including unrelated custom roles, `service_role`, authenticated owners and anonymous callers, are denied. The trigger also compares the full row after excluding the attestation-column allowlist, so the issuer cannot change applicant content even if a future grant is broadened. Migration cleanup of legacy, untrusted evidence is executed before the trigger is installed.

The PR #148 PostgreSQL integration fixture exercises the actual migration trigger with a disposable NOLOGIN/NOSUPERUSER/NOBYPASSRLS role, an unrelated custom role, service_role and authenticated owner. It also asserts that neither service_role nor the PostgREST authenticator can assume the issuer identity. The issuer fixture also exercises the existing personal-record ownership trigger; the migration grants only `USAGE` on `auth` and EXECUTE on `auth.role()` / `auth.uid()` so that trigger can inspect the invoking role. The fixture is synthetic and is not a production credential or independent provider verification. The migration creates the role only as `NOLOGIN NOSUPERUSER NOBYPASSRLS` and grants narrowly scoped column privileges/RLS policies. It does not create a login, password/secret, membership, runtime, or production credential; no production migration has been applied.

A read-only production role catalog inspection on 28 December 2026 returned:
- `postgres`: non-superuser, CREATEROLE, CREATEDB, LOGIN, BYPASSRLS;
- `supabase_admin`: superuser;
- `service_role`: NOLOGIN, NOCREATEROLE, BYPASSRLS;
- `authenticator`: LOGIN and member of `anon`, `authenticated`, and `service_role`.
No provider-attestor role was present. The database owner can technically provision a distinct role, but this inspection does not establish credential custody, a separate runtime, or safe connection-pooler configuration.

**Remaining implementation gaps:** the issuer can currently update the protected JSON/route fields in place; an immutable attestation ledger and separately authorized append-only revocation model are not implemented. No provider-specific verifier yet independently retrieves and validates official provider permission, adapter test provenance, exact application URL, evidence digest, expiry and revocation before issuance. The new identity guard is therefore a necessary control, not a complete provider-attestation system. Automatic application claims must remain fail-closed until the issuer and evidence model are implemented and independently reviewed.

The separate PR #158 disposable test fixture checks immutability in its own isolated schema. It does not substitute for immutable storage and revocation controls in the actual #148 migration.

## Non-goals

This proposal does not authorize automatic interaction with providers whose rules prohibit it, CAPTCHA/MFA bypass, automated legal declarations or signatures, or unreviewed submission. A verified permission attestation is a prerequisite, not permission to bypass any separate provider or user checkpoint.
