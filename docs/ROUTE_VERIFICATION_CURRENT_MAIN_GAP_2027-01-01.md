# Application route verification: current-main gap assessment

**Assessment date:** 1 January 2027  
**Repository baseline:** `main` at `2674f4b07e1d86e12d81640abbb7b2a2d59040f9`  
**Scope:** static source review only; no production database or deployment changes.

## Decision

Application route verification is not ready for production. The older integrated route-safety work in PRs #228, #238 and #239 is stale relative to the current main branch and must not be merged wholesale. Rebuild only after validating the live schema, current RLS and trigger behavior, queue RPCs, Edge Function authorization, and current UI contracts.

## Current-main source observations

The current `supabase/functions/velora-browser-application-package/index.ts`:

- Selects `verified_submission_url` and `submission_route_verified`.
- Constructs its target using `app.verified_submission_url || app.source_url`.
- Checks HTTPS and rejects embedded URL credentials.
- Does not require `submission_route_verified === true` before selecting the target.

This means the source/discovery URL remains a fallback destination when the verified URL is absent. The HTTPS check alone does not prove that a URL is an employer's official application form.

The current `browser-agent-console.html`:

- Labels the user action “Save and verify this official route”.
- Writes `verified_submission_url`, `submission_route_verified:true`, and a client-generated verification timestamp directly through the authenticated Supabase client.
- Therefore presents an owner-entered candidate URL as independently verified at the UI layer.

The current `submission-hub.html` similarly writes verified route fields directly from the owner-facing form. The route flag is not evidence of an independent verification event.

The current `velora-browser-agent-queue` checks that the route flag is true and that the URL begins with `https://`, but that check trusts the persisted flag. It does not independently establish who verified the destination or validate the URL's full authority boundary.

These are source-level findings, not proof that a particular user has exploited the behavior. Database constraints, triggers, grants, and deployed versions must be checked before drawing conclusions about the live production boundary.


## Read-only production database validation (1 January 2027)

The production project `gecptrxvdjwdtlktmmry` was confirmed `ACTIVE_HEALTHY` on PostgreSQL 17.12. Read-only catalog queries returned the following live boundary facts:

- `public.job_applications` contains `verified_submission_url` (text), `submission_route_verified` (non-null boolean), and `submission_route_verified_at` (nullable timestamptz).
- The live `job_applications_update_member` RLS policy applies to `authenticated` and checks only `private.is_org_member(organization_id)` in both USING and WITH CHECK. It does not constrain the three route-verification columns or require owner/admin role.
- `information_schema.column_privileges` reports `authenticated` has INSERT and UPDATE privileges on all three route-verification columns. `service_role` also has SELECT and UPDATE privileges on them.
- The only catalog trigger returned for `job_applications` is `trg_job_applications_submission_evidence`, BEFORE INSERT OR UPDATE, invoking `velora_guard_job_application_submitted()`. Its name and event declaration do not establish that it protects route-verification fields; its function body and behavior still need inspection and tests.
- The exact trigger function body was inspected. It enforces evidence and completed human-confirmed handoff requirements only when `new.status = 'Submitted'`; it contains no guard for `verified_submission_url`, `submission_route_verified`, or `submission_route_verified_at`. Therefore it does not close the route self-certification path identified above.
- The route-verification RPC name search returned no matching functions in the inspected public/private schemas.

This materially strengthens the concern beyond the UI source review: the live authenticated table policy and column grants appear to permit an organization member to write the route-verification fields directly. This is a confirmed privilege/policy configuration observation, not a completed exploit test. Do not assume that the submission-evidence trigger blocks these updates. Inspect its exact function body, inherited/default privileges, table-level grants, views, RPCs, and deployed Edge Function authorization before final exploitability classification.

**Immediate containment design requirement:** do not patch only the UI. A current-main rebuild must remove direct authenticated INSERT/UPDATE capability for the verified fields (including effective privileges inherited through PUBLIC or role membership), make verification changes available only through a narrowly scoped server-side verifier boundary, and add database tests proving ordinary authenticated members cannot self-certify, rewrite, or clear verification state. The shared `service_role` must not be treated as the independent verifier merely because it is server-side; its callers are numerous and must be separately constrained. No production permissions or data were changed during this inspection.

## Required rebuild design

1. **Separate candidate from verified data.** Owner-facing forms may save a candidate URL only. They must never write the verified URL, verification timestamp, or verified boolean.
2. **No discovery fallback.** Package generation must require `submission_route_verified = true` and a non-empty verified URL. It must never fall back to `source_url`, a listing URL, an aggregator URL, or a candidate URL.
3. **Independent verifier authority.** Define a narrow verifier principal and a server-side verification service. The principal must not be assumable by `anon`, `authenticated`, or the shared `service_role`. A `NOLOGIN` role alone is only a database boundary; it does not create a trusted verifier or prove that verification occurred.
4. **Evidence-backed verification.** Persist the verifier identity, checked timestamp, canonical destination, source listing, redirect chain, final host, verification method, and bounded evidence. Verify that the destination belongs to the employer/provider and is an actual application route, not merely an HTTPS page.
5. **Database enforcement.** Use narrowly scoped RPCs/privileges and triggers to prevent all untrusted roles from self-certifying or modifying verified fields. Test INSERT, UPDATE, role inheritance, SECURITY DEFINER behavior, owner changes, and attempts to clear/rewrite verification metadata.
6. **Safe URL handling.** Reject credentials, non-HTTPS schemes, malformed URLs, localhost/private/reserved IP destinations, unsafe redirects, and unapproved host transitions. Prevent DNS rebinding/SSRF in any server-side fetcher by pinning and revalidating resolved destinations. Do not follow arbitrary redirects.
7. **Queue and package consistency.** The claim RPC, Edge Function, package generator, browser extension, and UI must all enforce the same current verification state. Recheck freshness and revocation immediately before package generation and before any execution step.
8. **Human and provider boundaries.** CAPTCHA, MFA, consent, legal declarations, signatures, identity checks, fees, and unknown questions remain human checkpoints. Auto-submit remains disabled unless exact provider permission, adapter validation, owner authorization, and all independent release gates are proven.
9. **Migration safety.** Reconstruct the exact live table definitions, RLS policies, grants, triggers, and function owners before drafting a migration. Do not replay stale migration SQL or assume old PR test fixtures match production.
10. **Verification tests.** Add PostgreSQL 17 tests for each role and mutation path, Deno tests for package/queue gates, UI source-contract tests, redirect/DNS adversarial tests, stale/revoked-route tests, and an end-to-end staged test with synthetic records.

## Required acceptance gates

- Owner and shared service roles cannot create, update, clear, or re-certify verified route fields.
- Only the independently authenticated verifier path can set verification fields.
- Every verified URL has durable, auditable evidence and a freshness/revocation policy.
- No package or browser task can use a candidate or discovery URL.
- Invalid URL, redirect, DNS, credential, host mismatch, stale evidence, revoked evidence, and missing verifier cases fail closed.
- Queue and package generation agree on the same application, organization, owner, and route verification record.
- Current-main CI passes at the exact proposed head.
- Independent security review approves the database privilege model, verifier implementation, SSRF controls, and cross-component state transitions.
- Staging tests pass before any production migration or deployment is considered.

## Explicitly not done

- No production schema, data, RLS policy, trigger, function, or secret was changed.
- No migration was applied or replayed.
- No Edge Function was deployed.
- No route was independently verified.
- No application was opened, submitted, or marked successful.
- No auto-submit or scheduler was enabled.

## Related stale work

- PR #228: database route verification boundary.
- PR #238: browser package verified-route gate and URL resolver.
- PR #239: integrated candidate-route UX and database boundary.

Those PRs require a current-main rebuild and fresh CI/security review. Their prior approvals and CI do not transfer to a rebuilt implementation.


### Exact column-privilege detail and trigger scope

A follow-up single-statement catalog query confirmed the effective column-privilege rows returned by `information_schema.column_privileges`:

| Role | INSERT | UPDATE | SELECT | REFERENCES |
|---|---:|---:|---:|---:|
| `authenticated` | Yes, all three fields | Yes, all three fields | Yes, all three fields | Yes, all three fields |
| `service_role` | No column-level INSERT row returned | Yes, all three fields | Yes, all three fields | Yes, all three fields |
| `anon` | No | No | No | Yes, all three fields |
| `postgres` | Yes, all three fields | Yes, all three fields | Yes, all three fields | Yes, all three fields |

This is a column-privilege view, not a complete effective-privilege proof: table-level privileges, PUBLIC grants, role membership, default privileges, and SECURITY DEFINER execution paths must also be included in a full authorization matrix. The observed `authenticated` column-level INSERT/UPDATE grants are nevertheless sufficient to show that the current design does not reserve these writes for an independent verifier.

The trigger catalog returned exactly one non-internal trigger on `public.job_applications`:

`trg_job_applications_submission_evidence BEFORE INSERT OR UPDATE OF status, submitted_at, submission_reference, submission_evidence_url`.

Its function body checks only the `Submitted` transition: timestamp, a reference or HTTPS evidence URL, and a completed handoff whose evidence matches the authenticated human confirmer. It does not fire specifically for updates to the route-verification columns and contains no checks of those columns. The trigger therefore cannot be relied upon as a route-verification guard.

**Scope correction:** the above production catalog facts apply to `public.job_applications`. The owner-facing `submission-hub.html` flow also writes the separate `public.velora_submission_cases` data model; its own table grants, policies, triggers, RPCs and deployed submission-agent behavior require a separate authorization audit before the two workflows can be considered equivalent.


### Separate live `velora_submission_cases` boundary

A separate read-only catalog query inspected `public.velora_submission_cases`, which is written by the owner-facing submission hub and consumed by the submission-agent workflow. The results show:

- `authenticated` has table-level INSERT, SELECT, and UPDATE privileges on `public.velora_submission_cases`.
- `authenticated` also has column-level INSERT and UPDATE privileges on `verified_submission_url`, `submission_route_verified`, and `route_verified_at`.
- `service_role` has no table-level INSERT/UPDATE grant in the returned table-privilege rows, and no column-level INSERT/UPDATE rows for these route fields. Its returned table-level grants are REFERENCES, TRIGGER, and TRUNCATE; the returned column-level route privileges are REFERENCES only.
- `anon` has no table-level INSERT/UPDATE/SELECT grant in the returned rows; its returned table grants are REFERENCES, TRIGGER, and TRUNCATE, and its route-column privilege rows are REFERENCES only.
- `postgres` has table-level INSERT/UPDATE/SELECT/DELETE and column-level route-field INSERT/UPDATE/SELECT.

This is a second independent owner-write path, not merely a UI-only concern on `job_applications`. The current submission-hub code writes the verified route fields directly through the authenticated Supabase client. The production rebuild must therefore cover both tables and the full submission-agent path, rather than hardening only the job-application package generator.

The query did not return any `velora_submission_cases` trigger or RLS policy definitions; those remain to be inventoried in the follow-up schema reconstruction. Table-level grants are reported separately from column-level grants, so the route-column grants above are not the only privileges relevant to effective access.


### Submission-case RLS and trigger inventory

A separate live catalog query returned exactly three RLS policies for `public.velora_submission_cases`:

- `velora_submission_cases_insert_own` (authenticated INSERT): requires `created_by = auth.uid()` and membership in the row's organization.
- `velora_submission_cases_select_own` (authenticated SELECT): applies the same creator and organization-membership predicate.
- `velora_submission_cases_update_own` (authenticated UPDATE): applies the same creator and organization-membership predicate in both USING and WITH CHECK.

None of these policy expressions constrains `verified_submission_url`, `submission_route_verified`, or `route_verified_at`, nor do they require an independent verifier role. A separate trigger catalog query returned no non-internal triggers on `public.velora_submission_cases`.

This establishes that the owner/creator-scoped RLS policy is not a route-verification authority boundary, and there is no table trigger on this table to supply the missing field-level guard. It does not by itself test every view, RPC, inherited grant, or Edge Function path. The route boundary rebuild must explicitly cover INSERT as well as UPDATE: a creator can otherwise introduce already-marked-as-verified route fields when creating a submission case.
