# Provider attestation trust boundary

Status: design proposal only. This document does not authorize a migration, credential provisioning, function deployment, queue activation, or application submission.

## Decision

Do not treat a JSON claim written by `service_role` as independently verified provider permission. PR #148's latest migration now rejects writes by `anon`, `authenticated`, and `service_role`, including service-role writes made with BYPASSRLS. That is an important correction to the earlier revision. The remaining problem is that no independently verified issuer currently exists to produce legitimate attestations; the application remains fail-closed until one is implemented.

Provider permission and adapter-test results must be issued by a narrowly scoped verifier identity that is distinct from ordinary application Edge Functions and from the browser/client. The database must enforce that distinction, not merely rely on a caller-supplied `verified=true` field or descriptive JSON.

## Proposed minimum architecture

1. **Evidence intake is untrusted.** Browser input, owner-entered URLs, scraped listing text, and arbitrary HTTPS links are candidate evidence only. They must never directly set route, adapter, or provider-permission attestations.
2. **Provider-specific verification is fail-closed.** A verifier may issue permission only from an official provider API/permission response or an explicit, attributable vendor authorization. If official terms are ambiguous, prohibit automation, or do not cover the exact operation, status remains `unverified`. A terms URL plus a free-text clause is not proof.
3. **Adapter tests are separate attestations.** Record the adapter implementation/version, provider key, exact normalized application URL, test fixture/result, test-run ID, test time, and evidence digest. A generic successful HTTP request is not an adapter test.
4. **Use a distinct database principal.** Provision a dedicated, non-owner, non-`BYPASSRLS` attestor database role with only the minimum insert privileges for immutable attestation records. It must not be a member of `service_role`; normal Edge Functions and browser clients must not possess its credential. Do not use a `SECURITY DEFINER` wrapper that silently turns every service-role caller into the trusted issuer.
5. **Protect the database boundary.** PR #148 now implements the first half of this boundary: a trigger rejects protected writes from `anon`, `authenticated`, and `service_role`, even when the caller bypasses RLS. The current PR migration creates separate `NOLOGIN` `velora_provider_attestor` and `velora_provider_revoker` roles. The attestor receives only `INSERT` on the attestation table and `SELECT` on both attestation tables; the revoker receives only `INSERT` on the revocation table and `SELECT` on both tables. Neither role is granted to `service_role`, and neither is made login-capable. The migration does not provision credentials, deploy an issuer runtime, or establish credential custody. Those out-of-band staging steps remain unimplemented. The issuer must validate required fields, exact provider/URL binding, evidence hashes, issuer identity, issued-at/expiry bounds, and immutable record identity.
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

## Current verified gap — updated after PR #148 revision

PR #148's current migration replaces the earlier mutable application-row evidence guard with `private.guard_provider_attestation_append_only()` on the dedicated attestation and revocation tables. The trigger permits inserts only when `current_user` is exactly `velora_provider_attestor` or `velora_provider_revoker`, as appropriate, and requires the row's issuer/actor field to match that effective role. The migration revokes table privileges from `public`, `anon`, `authenticated`, and `service_role`; the dedicated roles are `NOLOGIN` and are not granted to `service_role`. The SQL regression fixture exercises service-role UPDATE/DELETE rejection and issuer UPDATE/DELETE rejection on the actual append-only tables. This corrects the earlier mutable-row design.

A read-only production role catalog inspection on 28 December 2026 returned:
- `postgres`: non-superuser, CREATEROLE, CREATEDB, LOGIN, BYPASSRLS;
- `supabase_admin`: superuser;
- `service_role`: NOLOGIN, NOCREATEROLE, BYPASSRLS;
- `authenticator`: LOGIN and member of `anon`, `authenticated`, and `service_role`.
No provider-attestor role was present. The shared `service_role` cannot create a role or assume a newly created attestor role by default. The database owner can technically provision a distinct role, but this inspection does not establish credential custody, a separate runtime, or safe connection-pooler configuration.

Therefore the remaining blocker is no longer the service-role guard. It is the missing independently verifiable provider-specific issuer and its credential-isolation design. PR #148 does not currently implement a verifier that retrieves/validates official provider permission and adapter evidence and then writes through a dedicated issuer identity. Until that exists, applications must remain unclaimable for automatic submission. Do not weaken the current guard or grant the shared service role membership in the attestor role.

A disposable PostgreSQL 17 role-boundary proof has been developed separately: it verifies a NOLOGIN/NOSUPERUSER/NOBYPASSRLS issuer, no service-role membership, trigger-level rejection even with broad service-role table grants, and append-only issuer behavior. It is test-only and does not create any production role or credential.

## Non-goals

This proposal does not authorize automatic interaction with providers whose rules prohibit it, CAPTCHA/MFA bypass, automated legal declarations or signatures, or unreviewed submission. A verified permission attestation is a prerequisite, not permission to bypass any separate provider or user checkpoint.

## Additional implementation gap — production rows are not append-only

The earlier concern that the issuer could UPDATE protected evidence columns applied to a prior migration design and is superseded by the current candidate migration. The current schema stores attestations in `public.velora_provider_attestations` and revocations in `public.velora_provider_attestation_revocations`; both are append-only, and their triggers reject UPDATE and DELETE even for the dedicated issuer/revoker roles. Revocation is represented by a separate event rather than rewriting an issued record. The SQL regression fixture now exercises issuer and service-role immutability, exact-scope binding, cross-scope replay rejection, revocation, and re-issuance. This is a candidate migration tested in disposable PostgreSQL—not a production migration already applied.

PR #148 now contains a candidate append-only schema in `supabase/migrations/20261228010000_append_only_provider_attestations.sql`. It adds subject/workspace/owner/provider/exact-URL-bound route, adapter-test and automation-permission records; a separate append-only revocation ledger; NOLOGIN issuer/revoker roles; RLS insert/read policies; database-level UPDATE/DELETE rejection; a central `automation_jobs` claim trigger; and an owner-scoped read-only check RPC. Existing mutable JSON has deliberately not been backfilled into this ledger. The new claim guard therefore rejects legacy-only evidence.

Both SQL claim RPCs now include the append-only subject-bound check in candidate selection, and the central job trigger repeats it at the running/claimed transition. The helper locks the selected immutable records and re-reads revocation after lock waits so a concurrent revocation serializes against a claim. The browser queue and private application-package endpoint recheck job-application evidence after claim, after file assembly, and at the final handoff boundary. The submission-agent queue similarly checks route/adapter attestations before and after submission-case document assembly. PostgreSQL regression coverage now exercises exact-scope matches, provider and cross-subject replay rejection, revocation, re-issuance, application claims and submission-case claims. These changes are a candidate implementation only. The current PR head `e9a1225a76e1470eacadd9ac8b35a51eb9fed5a8` has passing source-validation run `52412734965` and browser-worker run `52412734945`; both completed successfully. The disposable PostgreSQL role-boundary and multi-tenant/application authorization tests are included in the source-validation workflow. No production migration has been applied, and no issuer/revoker credentials or runtime have been provisioned. Independent security review remains outstanding.

### Claim and handoff consumers confirmed in the current branch

The mutable-evidence dependency is not confined to one RPC. The current provider-authorization migration reads `adapter_verification_evidence` in all of these paths:

- the legacy queue reconciliation that promotes or checkpoints `application_submission` jobs;
- both the enqueue and claim candidate predicates inside `velora_claim_browser_application_tasks(text, integer)`;
- both the enqueue and claim candidate predicates inside `velora_claim_submission_tasks(text, integer)`.

The browser handoff also re-reads `submission_route_verified`, `verified_submission_url`, `adapter_verified`, and `adapter_verification_evidence` in `supabase/functions/velora-browser-agent-queue/index.ts`. The private-document package endpoint separately checks the mutable route fields in `supabase/functions/velora-browser-application-package/index.ts`. These are independent trust-boundary consumers: replacing only one SQL predicate would leave another path relying on stale or forgeable state.

A production append-only implementation is not complete until every one of those consumers obtains the same active, unexpired, non-revoked attestation set bound to the exact subject, organization, owner, provider, and URL. The check must run inside each claim transaction and again before private-document release. A revocation inserted after an earlier claim must block subsequent package release and any new claim; it must not silently rewrite an in-flight submission outcome. Regression tests must cover both subject types and each consumer, including a revoke-between-claim-and-package-release case.

Until the candidate migration and all tests pass on the exact PR head and receive independent security review, the attestor and revoker must remain NOLOGIN and no provider attestations may be issued. Existing JSON evidence is not backfilled or promoted. The claim trigger and document-release checks require matching active append-only records, so legacy JSON by itself cannot authorize a claim or release.

