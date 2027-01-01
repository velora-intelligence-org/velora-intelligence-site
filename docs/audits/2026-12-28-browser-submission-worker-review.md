# Browser application and submission worker review

**Audit date:** 2026-12-28 (read-only production inspection)  
**Project:** `gecptrxvdjwdtlktmmry` / PostgreSQL 17  
**Scope:** Deployed `velora-submission-agent-queue` v5 and `velora-browser-agent-queue` v10, their claim/report RPCs, and relevant live RLS/column grants.  
**Disposition:** **Release blocker; production remains NOT READY.**

## Positive controls observed

- Both HTTP endpoints require a Bearer token and independently call `auth.getUser()`; neither trusts an unauthenticated browser worker.
- The submission-agent queue packages a claimed submission case and documents owned by the authenticated user. It sets `autoSubmitAllowed:false` and `routeMode:"fill_and_review"`; it does not submit.
- The browser-agent queue refuses a missing/unverified HTTPS route, records a blocked outcome and does not guess a URL.
- The browser-agent instructions explicitly retain CAPTCHA, MFA, legal declarations, signatures, identity checks, fees and unknown questions as human checkpoints.
- Claim RPCs use `FOR UPDATE SKIP LOCKED`, cap claims at three, and require authenticated profile automation/run-when-online settings. Report RPCs bind the running job to a worker ID and check the application/case creator.
- Both report RPCs preserve an uncertain submission state and block automatic retry when the outcome is unknown.

## Material trust-boundary findings

### 1. Provider permission and adapter evidence are self-assertable through current database grants

The deployed browser queue decides whether to set `autoSubmitAllowed=true` by reading `job_applications.adapter_verified` and JSON fields in `adapter_verification_evidence`. Its permission predicate accepts `explicit_vendor_approval=true` or a sufficiently long `terms_clause`, alongside a terms URL, timestamp and free-text permission basis.

The live catalog inspection found:
- `job_applications_update_member` permits an authenticated organization member to update any row in the organization; it is not restricted to `created_by`.
- Authenticated users have column-level INSERT and UPDATE privileges on `adapter_verified`, `adapter_verification_evidence`, `submission_route_verified`, `verified_submission_url` and `application_route`.
- The only inspected `job_applications` trigger guards changes to `status`, `submitted_at`, `submission_reference` and `submission_evidence_url`. It does not guard adapter or route-attestation columns.

Consequently, the browser worker's permission and adapter predicate is not an independently authenticated provider attestation. A user who can update an application row can supply the values the worker interprets as vendor permission and a passed adapter test. This is not evidence that anyone has done so or that a submission occurred; it is a live authorization-design weakness.

**Required correction:** move provider permission and adapter verification into an independently authenticated, append-only server-side attestation boundary. Revoke direct authenticated INSERT/UPDATE on attestation and route-verification columns, and enforce active attestation checks in the claim RPC and immediately before any submission action. Do not accept caller-set JSON, booleans, timestamps, or free text as proof of provider permission.

### 2. Receipt reporting is a candidate signal, not provider-confirmed evidence

The browser endpoint accepts `receipt_detected` when the worker supplies a recognized success phrase and an HTTPS confirmation URL. It checks that the confirmation host is the verified portal host or a subdomain, then calls the SECURITY DEFINER report RPC. The RPC records `execution_state='receipt_detected'` and stores caller-supplied report JSON, reference and URL; it does not fetch or cryptographically verify the provider confirmation.

The submission-case report RPC similarly accepts a caller-supplied non-empty reference or any HTTPS URL and records `receipt_detected`. Neither RPC proves the portal accepted the application. Keep this state explicitly provisional and never count it as a verified submission receipt or successful outcome.

**Required correction:** use a separate `receipt_candidate` state until independent evidence validation succeeds. Verify provider-specific receipt content or signed callback against an exact allowlisted portal identity and the application/attempt; retain the raw evidence securely with provenance and timestamps. Do not infer trust from a success phrase, hostname suffix, or user-supplied URL.

### 3. Claim and report routines require staged contract tests

The SECURITY DEFINER claim/report routines are executable by `authenticated` and perform their own `auth.uid()` checks. This is a positive baseline, but tests must cover organization-member cross-row updates, forged adapter/permission fields, stale/revoked attestation, exact-host versus subdomain receipt URLs, duplicate/concurrent claims, worker lease theft, uncertain outcomes and replayed reports.

## Safe next steps

1. Design and test a narrow server-only route/adapter attestation schema and runtime issuer; connect it to the active claim and execution predicates.
2. Add column-level privilege and RLS tests proving authenticated users cannot forge or mutate provider permission, adapter verification, or source-route attestations.
3. Rename or downgrade all caller-reported receipt states to candidate/unverified; add provider-specific verification before a verified receipt can be recorded.
4. Exercise browser and submission queues in an isolated staging environment, including adversarial and concurrency cases, before any production deployment.
5. Obtain independent security review and follow the existing PR #148 attestation dependency; do not merge or apply migrations until the issuer, credential custody, revocation and staging rehearsal are independently validated.

## Change boundary

All checks were read-only. No Edge Function was invoked, no production row or privilege was changed, no migration or deployment was applied, and no application was submitted. No provider credential, mailbox content or secret was accessed.
