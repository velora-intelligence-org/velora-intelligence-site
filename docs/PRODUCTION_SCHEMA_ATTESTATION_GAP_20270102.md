# Production schema and provider-attestation gap — 2 January 2027

## Read-only production evidence

Project: `gecptrxvdjwdtlktmmry` (PostgreSQL 17, `eu-west-1`).

A bounded read-only SQL query completed successfully against production and returned:

- Applied migration rows: **154**.
- Latest recorded migration version: **`20261225002058`**.
- `to_regclass('public.velora_provider_attestations')`: **NULL**.
- `to_regclass('public.velora_provider_attestation_revocations')`: **NULL**.
- `to_regprocedure('public.velora_check_provider_attestations(text,uuid,uuid,uuid,text,text,boolean)')`: **NULL**.

A separate read-only role query returned no rows for either `velora_provider_attestor` or `velora_provider_revoker`. The existing `anon`, `authenticated`, and `service_role` principals were present; none had membership in those absent dedicated roles.

This establishes that the provider-attestation schema and dedicated database principals proposed in PR #148 are not present in the inspected production database. It does not establish the state of every production object or migration; the complete migration chain and backup/recovery plan still require reconciliation.

## PR #148 review snapshot

At head `3d27c8d02b38fbc2572c3c57aefd76751301d5d3`:

- Browser-worker validation run `52620259035`: success.
- Velora source validation run `52620259055`: success.
- GitHub PR metadata reports `mergeable=false`.
- `velora-security-reviewers` is requested, but the current review listing contains no review from that team and the inline review-thread listing is empty.

The PR migration deliberately leaves the attestor and revoker roles NOLOGIN and does not provision an issuer. Its evidence columns currently accept any non-empty JSON object and a minimally non-empty reference string; the migration itself documents that cryptographic issuer provenance, source/adapter digests and permission-scope validation are not implemented. The browser queue in this PR explicitly sets `autoSubmitAllowed=false` and `routeMode="fill_and_human_review"`, so it does not enable automated portal submission.

These facts mean the PR is not a production-ready issuer implementation. The successful CI runs establish isolated repository tests only.

## Required next gates

1. Reconcile the 154 production migration records with the full repository migration history and live schema before any DDL.
2. Design and independently review a versioned, cryptographically verifiable provider assertion format that binds issuer identity, provider, subject, workspace, owner, exact URL, permission scope, source digest, adapter implementation/test digest, issue/expiry and revocation.
3. Implement an isolated issuer runtime and credential custody model; do not grant or activate the NOLOGIN roles until the issuer has been independently reviewed and staged.
4. Add negative and concurrency tests for forged/minimal evidence, scope mismatch, replay, expiry, revocation races and issuer compromise.
5. Establish and test recoverable database plus Vault/secret backup and restore before any production migration.
6. Complete independent `velora-security-reviewers` review and exact-head mergeability/CI gates.

## Safety statement

This was read-only inspection and documentation. No production migration, SQL write, role grant, function deployment, secret registration, queue activation, application submission, payment, email, purchase, plan upgrade or production setting change was performed.

**Release decision: NOT PRODUCTION READY.**
