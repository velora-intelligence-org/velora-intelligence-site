# Provider authorization attestation protocol — design RFC

**Status:** design only; not implemented, not provisioned, and not production authorization.  
**Decision:** retain fail-closed browser submission until this protocol (or an independently reviewed equivalent) is implemented and proven in staging.

## 1. The claim we actually need to prove

A browser queue must not infer provider permission from mutable application JSON, a URL, a provider name, a successful page load, a generic terms checkbox, or a test fixture. It needs a current, exact-scope authorization assertion for one provider integration.

The assertion must distinguish three different facts:

1. **Provider-issued permission:** the provider itself has granted an account, app, API client, or other principal a specific permission. Accept a provider-signed artifact only when the provider publishes a verifiable signature format and trusted verification keys.
2. **Evidence-reviewed permission:** where the provider does not issue signed permission artifacts, an authorized Velora evidence authority has reviewed official, attributable provider evidence and signed a bounded statement about what that evidence establishes. This is an internal evidence attestation, **not** a claim that the provider cryptographically signed or endorsed Velora.
3. **Adapter conformance:** a specific adapter build and test suite passed the defined tests against the permitted route and behavior. This does not itself establish provider permission.

These claims must remain separate in the data model and UI. A provider's public API documentation proves that an API is documented; it does not prove that this account has access or that automated submission is permitted. An internal evidence attestation cannot expand the permission stated in the underlying provider evidence.

## 2. Desired execution behavior

Routine per-application human review is not a product requirement. After standing owner opt-in, a verified-open opportunity, a current exact-scope provider authorization, a passing adapter attestation, a valid official route, and an idempotent submission/receipt path are all established, ordinary applications may proceed automatically.

Human interaction remains mandatory only when the provider requires it (CAPTCHA, MFA, identity checks, interactive confirmation), when a legal declaration or personal signature is required, when contracts or spending are involved, when required facts are missing, or when submission outcome is uncertain. No system may bypass provider controls, rate limits, terms, or legal requirements.

## 3. Trust architecture

### 3.1 Evidence package

Before issuance, create an immutable evidence package with:

- provider legal/product identity and official domain;
- exact provider account, tenant, app/client, and owner scope where applicable;
- attributable official policy, API documentation, developer-console grant, or written provider approval;
- canonical source URL, retrieval timestamp, publication/effective date if known, and SHA-256 digest of the captured source bytes;
- exact permission verbs and objects (for example read, create draft, submit, upload, status read), with a separate explicit boolean for automated final submission;
- exact permitted hostnames, path prefixes or route identifiers, HTTP methods, API endpoints, and environment (sandbox/production);
- account-level opt-in or provider grant evidence, with secret values redacted;
- provider restrictions: rate limits, allowed automation, required interactive steps, data retention, geography, and prohibited actions;
- adapter source commit, build artifact digest, test-suite digest, test run URL/ID, test environment, and result;
- evidence reviewer identity, review decision, review timestamp, and any unresolved ambiguity.

A source URL or digest alone is not evidence of permission. Preserve a safe, access-controlled copy or immutable evidence reference so later reviewers can inspect what was actually reviewed. Do not store credentials or personal secrets in the evidence package.

### 3.2 Issuer and signing boundary

Use an isolated evidence-issuance service with workload identity and a signing key held in a managed KMS/HSM or equivalent boundary. Do not put the private key in Git, migrations, browser code, ordinary application tables, importer functions, or a shared Supabase Edge Function secret namespace unless platform isolation has been demonstrated and independently reviewed.

The issuer must:
- authenticate its workload and its authorized reviewer/operator;
- accept only an immutable evidence-package ID and an explicit review decision;
- enforce separation of duties for high-risk provider permissions;
- sign only claims that are supported by the package;
- never infer permission from adapter success;
- emit an append-only issuance audit event;
- support immediate revocation, key rotation, and incident disablement;
- have no authority to submit applications itself.

A NOLOGIN PostgreSQL role is a privilege boundary, not an issuer identity. A service-role call, caller-supplied issuer string, JWT metadata, request header, or database GUC is not proof of an independently authenticated issuer.

### 3.3 Two permitted attestation origins

- **provider_signed**: provider-signed grant/consent is cryptographically verified against provider-controlled keys and the exact documented provider verification method.
- **velora_evidence_reviewed**: the isolated Velora evidence authority signs a statement recording the evidence package, reviewer decision, source digests, and narrow interpretation. The signature proves which Velora authority issued the review; it does not turn the source into a provider signature.

If the provider evidence is ambiguous about automated final submission, the assertion must set auto_submit=false. Do not convert "API available", "browser automation technically possible", or "terms not found" into permission.

## 4. Signed claim schema

Use a versioned, strict, canonical payload and a standard signature envelope. Candidate format: RFC 8785 JCS canonical JSON plus RFC 8037 EdDSA/Ed25519 detached JWS, subject to pinned library/runtime conformance tests. Reject duplicate JSON member names before parsing, unknown fields, invalid UTF-8, malformed base64url, oversized input, and non-canonical or unsupported values.

Required signed claims:

- protocol: fixed protocol identifier and version;
- attestation_id, issuer_id, key_id, issuer_kind;
- provider_id, provider_account_id (or explicitly account-independent scope), organization_id, owner_user_id;
- official_evidence_package_id, evidence content digest(s), canonical source URL(s), retrieved-at and effective dates;
- permission_scope: exact actions, resources, hosts, route/path scope, HTTP methods, environment, and explicit auto_submit boolean;
- restrictions: rate limits, required human steps, geography, data handling, and expiry constraints;
- adapter_id, adapter source commit, build digest, test-suite digest, CI run ID, and test result;
- issued_at, not_before, expires_at, nonce, and revocation/status reference.

Bind the application submission decision to the exact provider, account, organization, owner, route, hostname, action, adapter digest, and environment. A permission for read-only API access must never authorize a submit action. A sandbox grant must never authorize production. A provider account change or adapter build change invalidates the corresponding attestation until re-issued.

The signature covers the complete canonical statement with domain separation. The verifier must check key validity/revocation, issuer status, exact scope, evidence package digest, time bounds, nonce uniqueness, and current adapter/test digest. Prefer asymmetric verification so the database holds public keys only.

## 5. Database and claim-time invariants

Store issuer/key metadata, immutable evidence-package metadata, signed statements, revocations, and nonce consumption in a private schema. Public application rows may hold a reference/summary only; they are never authoritative.

At claim time, the trusted verifier must re-check:
1. owner standing opt-in and exact application ownership;
2. fresh verified_open source status and source URL identity;
3. exact official provider route and account scope;
4. provider attestation signature, issuer kind, key status, expiry, and revocation;
5. explicit permission for the requested operation, especially auto_submit=true;
6. adapter source/build/test digest matches the currently deployed adapter;
7. rate/concurrency limits and provider-specific constraints;
8. no outstanding mandatory human step;
9. idempotency key and duplicate-submission guard;
10. receipt capture and uncertain-outcome reconciliation path.

The final claim/finalization must be race-safe and transactional. Re-read revocation and key state at the final authorization boundary. A stale or revoked assertion must fail closed. A browser client must not be able to mint, renew, widen, or revoke an attestation.

## 6. Revocation and change management

Revoke immediately when provider policy changes, account access is removed, credentials are rotated or compromised, a route changes, the adapter changes, a test fails, evidence is withdrawn, or a security incident occurs. Revoke the relevant scope, not merely the whole provider, where safely possible.

Re-issuance requires new evidence retrieval and digest, a fresh decision, adapter conformance evidence, and a new signed assertion. Never edit an issued statement in place. Keep historical statements and revocations append-only for audit.

## 7. Required negative tests

The verifier and database integration suite must reject:

- arbitrary/minimal JSON evidence and a syntactically valid but unsigned assertion;
- a signature from an unknown, expired, disabled, or revoked key;
- a Velora evidence-reviewed assertion represented as provider-signed;
- evidence URL not on the official provider domain or digest mismatch;
- provider/account/workspace/owner/route/host/path/method mismatch;
- read-only or sandbox permission used for production submission;
- missing auto_submit=true, or permission text that is ambiguous;
- adapter source, build, test-suite, CI commit, or deployed digest mismatch;
- unsupported provider, unknown claim, duplicate JSON key, altered payload, invalid signature, nonce replay, expired/future assertion;
- revocation racing with claim, owner opt-out racing with claim, duplicate application submission, and a timeout after provider acceptance;
- source status stale, future-dated, closed, inconclusive, or tied to a different source record.

Positive tests must include both supported origins and demonstrate that the UI labels their provenance accurately.

## 8. Staging and release sequence

1. Choose one provider with explicit, attributable official evidence and a test/sandbox route. Do not start with a provider whose policy is ambiguous.
2. Implement the immutable evidence package and isolated issuer boundary; prove key custody and workload identity.
3. Implement the strict parser, canonicalization, signature verifier, key registry, revocation path, and claim-time database transaction.
4. Test provider-signed and internally evidence-reviewed cases separately, including all negative tests above.
5. Bind adapter source/build/test digests to the exact deployed adapter.
6. Run isolated PostgreSQL 17 migration tests from the verified production baseline and clean install.
7. Obtain independent security review of issuer custody, provider evidence, signature protocol, database privileges, and recovery.
8. Stage in provider sandbox; test successful, rejected, duplicate, timeout/uncertain, and revoked paths.
9. Only after separate release approval, enable one provider and a small canary. Preserve automatic operation without routine per-application approval once all gates pass.

## 9. Explicit non-goals and current disposition

This RFC does not assert that any provider currently permits Velora to auto-submit. It does not provision a key, activate a database role, change production schema, deploy an issuer/verifier, alter a cron schedule, enable browser submission, or authorize any live application.

Until implementation, staging evidence, and independent review exist, browser packages remain autoSubmitAllowed=false and routeMode=fill_and_human_review. This is a temporary security hold, not the intended ordinary application workflow.
