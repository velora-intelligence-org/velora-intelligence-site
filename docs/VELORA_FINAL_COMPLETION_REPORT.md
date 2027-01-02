# Velora final completion report

**Assessment date:** 2 January 2027  
**Repository:** `velora-intelligence-org/velora-intelligence-site`  
**Baseline:** `main` at `d1e930a60a59e9c2a8ed0725e00a2026f55392a2`  
**Production URL:** `https://velora-intelligence-site.vercel.app`  
**Supabase project:** `gecptrxvdjwdtlktmmry` (`eu-west-1`, PostgreSQL 17)

> **Historical snapshot warning:** Sections describing baseline `2a8a196f...` and older run IDs below are retained for audit history. The authoritative live repository/PR status is refreshed under “Current Vercel and repository refresh — 1 January 2027, 22:30 UTC.”

## Release decision

**NOT READY FOR PRODUCTION GO-LIVE.** Repository-level checks pass on the current `main`, but production deployment freshness, database migration provenance, security review, and end-to-end provider workflows are not proven. No production database migration, Edge Function deployment, scheduler activation, payment, email, application submission, or domain-routing change was performed.

The current-main source validation run `53072546796`, GitHub Pages deployment run `53072546871`, and website health run `53072583514` completed successfully for the exact baseline SHA above. The health workflow checked 16 critical Vercel pages (including `/`, `/auth.html`, `/dashboard.html`, `/opportunity-desk.html`, `/submission-operations.html`, and `/platform-connections.html`); each returned HTTP 200. Its live Supabase probes also confirmed canonical-origin CORS and HTTP 401 for unauthenticated Gmail OAuth and Paystack POST requests. This verifies reachable routes and unauthenticated rejection, not authenticated feature completion or the deployed code's SHA.

## Historical work and verification (older baseline; superseded below)

- Added an enabled-only legacy source registry fixture for #229. It verifies that the migration's archival snapshot preserves the original `enabled=true` state and that the fail-closed reset sets it to `false`, even when all other trust fields have reset defaults.
- The SQL fixture passed against disposable PostgreSQL 17: `PASS: opportunity verification and source-rights write guards`.
- The atomic source-reservation fixture passed against disposable PostgreSQL 17, including its refresh-policy-change case for #161.
- `node tools/validate-site.mjs`: passed, checking 430 source/document files and 133 HTML pages.
- `node --test tools/test-*.mjs`: 104 passed, 0 failed, 0 skipped.
- The targeted regression changes and this report have not yet been merged; they are under review in PR #286, branch `remaining-work-main-2027-01-01`. The original regression commit is `60b9c9cd3193112f9c67799931a911a9b52126a7`. These changes do not alter production behavior.

## Production and deployment evidence

| Check | Current evidence | Result |
|---|---|---|
| Production pages reachable | Main health run `53072583514`; 16 canonical Vercel routes returned HTTP 200 | Verified at check time |
| Canonical domain's Vercel project ownership/alias | Vercel account/project metadata was not accessible from this session | Not verified |
| Latest intended SHA deployed to Vercel | No authenticated Vercel deployment inventory/log access; GitHub health checks do not identify the serving build SHA | Not verified |
| Vercel production deployment READY | No refreshed deployment record available | Not verified |
| Vercel previews | Current PR #318, #319, #321 and #322 status descriptions say “Canceled by Ignored Build Step” for both projects | No READY preview; canceled is not successful deployment evidence |
| Current Vercel configuration/environment scopes | No `.vercel/project.json`; no Vercel CLI authentication | Not verified |
| Supabase production runtime probes | Health run confirmed OAuth and Paystack CORS and unauthenticated 401 behavior | Narrow checks passed; full runtime state not verified |
| Production schema/function/migration parity | Last checked drift report is dated 31 Dec 2026; no authorized fresh catalog access was available for this pass | Not verified; release blocker |
| GitHub Pages | Deployment run `53072546871` succeeded on the baseline SHA | Verified separately from Vercel |

The earlier `build-rate-limit` observation is historical and is not the current reason shown by the refreshed PR statuses. Current deployment status descriptions report the ignored-build-step cancellation. No paid upgrade or quota workaround is authorized. A successful GitHub Pages run or a historical READY Vercel deployment is not proof that current `main` is deployed to the canonical production domain.

## Historical issue ledger snapshot

At the earlier GitHub snapshot, 19 issues were listed in this ledger. Their individual states were not refreshed in this pass. Repository completion and production completion are tracked separately; the dispositions below are historical unless supported by the exact current evidence later in this report.

| Issue | Current disposition |
|---|---|
| #69 | Read-only verifier and bounded status worker are on `main`; approved PR #281's official staging contract failed because the staging request did not return a trustworthy response (run `53071234408`). Keep open pending provider connectivity and a successful exact-identity staging run. |
| #74 | Outbound email remains disabled. Production schema/function parity, end-to-end reconciliation, independent security review, and release authorization are outstanding. |
| #160 | Independent receipt evidence verification is not demonstrated. A worker-reported URL/reference must not be treated as proof; production-shaped staging and an independently verified receipt path remain outstanding. |
| #161 | Reservation re-evaluation when refresh policy changes is implemented on `main`; the PostgreSQL reservation fixture passed in this pass. Production deployment and live behavior remain unverified. |
| #162 | Geography normalization with raw jurisdiction and unknown-eligibility provenance is not complete on current `main`; do not infer applicant eligibility from issuing country. |
| #163 | Creator-bound worker heartbeat enforcement is present on `main` and covered by current CI. Production migration/function deployment and live authorization verification remain outstanding. |
| #180 | Claim-time approval, provider-specific permission, and task-owner checks are not proven end to end against the production schema and worker boundary. |
| #183 | Caller-forged source-run accounting is not proven closed across all write paths, database permissions, and service callers. |
| #212 | Production migration ledger/schema provenance remains unreconciled. Do not replay the repository migration directory against production. |
| #217 | Supplier/tender review authority is not verified at the PostgreSQL boundary against the actual production schema and role grants. |
| #219 | OAuth Vault RPC access by shared service-role callers remains unresolved pending exact production routine/ACL inventory and an isolated least-privilege writer design. |
| #221 | Current referral-revenue source rejects unsupported user-supplied receipt evidence; production deployed-function/schema parity and a truthful end-to-end payment test remain unverified. |
| #222 | Canonical-origin CORS is present in the shared source helper. Current health probes do not establish the deployed referral engine's exact origin policy; keep open pending a direct production preflight check. |
| #223 | Current browser package source uses the canonical origin and verified-route gate; current deployed function version is not established. |
| #224 | Current submission sync migration checks current workspace membership. Production migration status and cross-tenant/removed-member runtime tests remain unverified. |
| #225 | Current package builder requires a verified official submission URL and does not fall back to the opportunity source URL. Independent route-verification authority and deployment remain unresolved. |
| #227 | Applicant-bound answer confirmation and durable confirmer provenance are not verified at the database boundary. |
| #229 | Main migration snapshots and disables unproven enabled sources. This pass adds the missing enabled-only regression fixture; production application remains unverified. |
| #231 | Atomic, retry-safe portal-question capture is not verified against a source-controlled schema and concurrent production-shaped tests. |

## Subsystem status

| Subsystem | Status | Evidence or remaining gap |
|---|---|---|
| Frontend and static site | Implemented; source validation and route health passed | The health check proves HTTP reachability, not authenticated journeys or current Vercel build identity. |
| Authentication and tenant isolation | Partially implemented | Targeted checks exist; full tenant/role matrix against current production schema is not available. |
| Opportunity ingestion and verification | Partially implemented | Current-status verifier is source-controlled; official Grants.gov staging contract failed before a trustworthy response. Global coverage and eligibility are not established. |
| Application preparation and submission | Implemented-awaiting-review | Verified route is required in current package source. Portal capture and answer confirmation now have source-controlled replay/provenance migration and PostgreSQL 17 fixture coverage; independent route authority, claim-time provider gates, package/deployment parity and independent receipt evidence remain open. |
| Commerce and payments | Implemented-awaiting-review | Repository now has a narrow Paystack writer RPC, modern-signature-only webhook path, separate server-verification evidence, and PostgreSQL 17 fixture coverage. Sandbox and production migration/deployment remain outstanding; no real payment was attempted. |
| Email and outreach | Safely disabled; not release-ready | No live sends; production parity, release gates, and independent review remain open. |
| Database and migrations | Not release-ready | Migration history is materially drifted; production ledger reconciliation and a production-equivalent PostgreSQL 17 staging rehearsal are missing. |
| Background workers and schedules | Not release-ready | No disabled workers/schedulers were activated; ownership, authorization, retries, and runtime evidence remain incomplete. |
| CI/CD and static validation | Implemented; current-main checks passed | Both Vercel project checks report build quota failures on recent PR heads; Pages is a separate deployment target. |
| Monitoring, backups, recovery | Not verified | No fresh restore/rollback rehearsal or comprehensive production observability review was performed. |
| Browser extension and mobile/desktop E2E | Not verified end to end | No full synthetic browser workflow suite was run against an authorized staging environment. |

## Pull request and CI status

- Repository inventory refreshed after opening this PR: 19 open issues and 82 open pull requests.
- Current `main` source validation: run `53072546796`, success.
- Current `main` GitHub Pages deployment: run `53072546871`, success.
- Current `main` website health: run `53072583514`, success.
- Grants.gov official staging contract: run `53071234408`, failed because the shared adapter could not obtain a trustworthy response from official staging. Do not treat this as a successful provider verification.
- PR #281 is approved but remains open with the failed provider staging check and Vercel quota failures.
- PR #283 remains open at head `97fe3c5ba12d941338f9ee0df538b47e0ad7cde1`; review is required and both Vercel project checks failed from build-rate limit. It is not merged.
- PR #286 contains this pass's enabled-only source-reset fixture and refreshed evidence documents on `remaining-work-main-2027-01-01`; the initial regression commit is `60b9c9cd3193112f9c67799931a911a9b52126a7`. The latest recorded PR-status query was at `f5972c19845bcf7396a671034ad20990780b1142`; the following commits only refreshed documentation.
- At PR #286 code/test head `f3189baec9246caeb6286ce40ab90aea02f6e17a`, source-validation run `53099252700` and public-schema permission run `53099252679` both concluded `action_required`; neither is evidence of a completed exact-head CI pass. Both Vercel project checks reported “Canceled by Ignored Build Step.” A repository maintainer must handle workflow approval under repository policy; no check was bypassed.
- PRs #279 and #282 are merged to `main` after approval and successful source/database checks; their Vercel project checks also report build-rate limit.
- No PR was merged, branch protection bypassed, or production release action performed in this completion pass.

GitHub secret-scanning returned no open alerts. The repository code-scanning endpoint returned `404 no analysis found`, so no CodeQL/code-scanning result is available for this assessment. A dedicated local path scanner and coordinated parallel-validation tool were not available; local validation reported no obvious secret literals, and a targeted credential-pattern scan of modified files found no matches. These checks do not replace required independent review.

## Release gates

Before go-live, an authorized owner/release operator must provide or arrange:

1. Vercel project access to verify canonical alias ownership, project settings, deployment logs, environment-variable presence/scopes, and exact deployed SHA; resolve the account build quota without an unapproved purchase.
2. Repository maintainer action on PR #286's `action_required` workflows and required review; do not bypass either.
3. An explicitly authorized, production-equivalent Supabase staging environment and read-only production catalog access to reconcile schema, migration ledger, deployed functions, ACLs, RLS, triggers, schedules, and secrets by presence only.
4. Exact-head independent security review for the security-sensitive database and execution changes.
5. Successful provider-approved staging tests for Grants.gov, Paystack sandbox, Gmail test fixtures, Shopify test mode, portal questions, and receipt verification.
6. Reviewed migration ordering, rollback rehearsal, backup/restore rehearsal, and explicit production release authorization.
7. Continued disabled state for outbound email, automated submissions, payments/transfer automation, and protected workflows until their specific safety gates pass and activation is separately authorized.

See [`VELORA_REMAINING_BLOCKERS.md`](VELORA_REMAINING_BLOCKERS.md) for the actionable blocker register.


## Exact-head continuation — 1 January 2027

PR #286 head 77338dc47967f09231eb8684502a3eb9dadbc66c is based on current main 2a8a196f050d570c2845a12c1d1d15308c0ab566. Exact-head GitHub Actions source validation run 53104758831 and public-schema permission run 53104758839 both completed successfully. The source run's seven jobs all passed, including PostgreSQL 17 Paystack receipt, PostgreSQL 17 portal capture, Shopify Vault runtime, Shopify OAuth E2E, and Shopify migration tests. The portal PG17 test includes new over-limit and non-array option regressions. The Paystack PG17 fixture was repaired after a real test failure and now passes.

These are repository CI results only. The Paystack fixture still does not reproduce the current production guard_global_revenue_verification() trigger or prove an unforgeable verifier principal. The shared-service-role-executable receipt RPC remains a critical security/compatibility blocker. Independent velora-security-reviewers review is requested but not submitted. PR #286 must not merge until the Paystack trust boundary is reconstructed and reviewed.

At the prior Vercel inspection, a READY deployment at `b57ae4abf0f287dba918da8f1273fef320277d45` was recorded. That is historical only. Current production deployment identity was not refreshed in this session; the latest PR previews are canceled by the ignored-build-step setting. No production actions or paid changes were made.

**Readiness decision remains NOT PRODUCTION READY.**

## Live continuation — 2 January 2027

This section supersedes earlier “current status” statements in this report where they differ. Repository state was refreshed at 2027-01-02T05:38:24Z: default branch `main` remains `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f`; 23 pull requests are open. No pull request was merged and no production configuration was changed.

### Vercel ignored-build-step blocker

The exact-head Vercel check contexts for PRs #318, #319, #321 and #322 say “Canceled by Ignored Build Step.” Their GitHub check conclusions may appear successful, but the deployments are **CANCELED**, not READY; no preview smoke test can be claimed. Latest inspected heads and deployment records:

| PR | Head SHA | `velora-intelligence-site` | `velora-intelligence-site-org` |
|---|---|---|---|
| #318 | `05c01885da96345d418536665ab2c68c09ae77e7` | Canceled: `GTg5JTZm8JCRW2H2fa3bMtvdiYT4` | Canceled: `CuNa7oEjTdFU1ajPPKHecLvNA1Yk` |
| #319 | `73adb30cce39f92e09a4dc23a9ee4267dc3ab3a1` | Canceled: `32MpcT8GwpeYKjsvKGCrZXZTNhsS` | Canceled: `9U5Mrdnb1mMqTfTqq9mmbQJ2gpDa` |
| #321 | `399151158b4c6ad25e2e0985ea439c0adde778f2` | Canceled: `5fc6wNPk2zJGVT5TvG6wMnGtEnKk` | Canceled: `ANENLr87YDuPKybEGjm7h71nPZA5` |
| #322 | `03961bae73be1458168c4b27ceff87449ebb1c4e` | Canceled: `HNvDhGxbyG5a9oYwx1ey9NibqAb8` | Canceled: `5pXddC2brdjnAC9vG5t4Ad5FwnmX` |

PR #322 adds `tools/vercel-ignore-build-step.sh`, its isolated regression test, and CI integration. The shell regression test passed locally. The script skips only verified documentation-only non-production changes and fails open to build when relevant changes, production, or missing Git metadata are present. It is not yet on `main`; neither Vercel project was reconfigured. **Owner action required:** in both project settings, first verify repository binding and root directory, then set Ignored Build Step to `sh tools/vercel-ignore-build-step.sh` for PR #322, whose head contains the script. After it is merged, update other PR branches before relying on that command there. Require READY deployments associated with the exact commit and passing preview smoke tests. Do not treat cancellation as success or transfer/delete either project.

The last recorded Vercel project inventory in `VELORA_FINALISATION_READINESS_REPORT.md` described `velora-intelligence-site` as attached to the requested `velora-intelligence-site.vercel.app` production domain but linked to `odorhenry002/velora-intelligence-site`, and `velora-intelligence-site-org` as linked to this organization repository with its separate `velora-intelligence-site-org.vercel.app` domain. That is historical inventory, **not freshly verified project configuration**. A new Vercel dashboard/production probe was blocked because DNS resolution for both `vercel.com` and the production host failed in this session. Project ownership, current root directories, settings, exact deployed production SHA, and current application health remain unverified. No production deployment was attempted.

### Pull requests, security fix, and validation

All currently listed focus PRs target `main` except the older stacked work noted below. #318, #319, #321 and #322 remain open and blocked from merge. The `velora-security-reviewers` team is requested on #318 and #319, but neither has a submitted review. PR #318's exact-head Actions runs require maintainer approval (`action_required`); its exact-head Vercel deployments are canceled. PR #322's exact-head Actions runs also require maintainer approval, and both previews are canceled. PR #321 has no review request recorded; its refreshed report commit's corresponding source/schema/staging runs remain `action_required`, and both previews are canceled. These are not passing CI or preview evidence.

The current-main security review identified a medium SSRF risk at `supabase/functions/velora-opportunity-source-verifier/index.ts:95`: the previous outbound fetch did not pin the validated DNS destination. PR #318 contains the pinned HTTPS implementation and now includes exact-head follow-up commit `f2f5ddeb06e79080ecf0871bbd10f439bb1c5e84`, adding redirect non-follow behavior, real local TLS hostname-match/mismatch checks, original-host TLS binding, IPv4-mapped IPv6 DNS rejection, a valid serverAuth leaf fixture, and corrected timeout cleanup. A disposable Deno 2.1.4 container using the system CA store ran the two exact test files successfully: **35 passed, 0 failed**, including the TLS hostname mismatch and timeout cleanup cases. This is reproducible local Deno evidence, not GitHub CI evidence; exact-head GitHub workflow approval remains open. The formal independent team review is also outstanding. A separate bounded read-only review of PR #319 previously found no actionable security vulnerabilities at head `73adb30cce39f92e09a4dc23a9ee4267dc3ab3a1`. Exact-head disposable PostgreSQL 17 testing later exposed a fixture assertion failure, and PR #319 now adds commit `0284d105373e8ed23beb34f104f9c2f5a7d76c67`, explicitly recreating legacy ledger grants in the fixture and adding migration revocation for `PUBLIC`, `anon`, `authenticated`, and `service_role`. A clean PG17 rerun passed, and the seven-node Paystack contract suite passed. The formal independent team review remains outstanding. Do not describe the #318 finding as fully cleared until exact-head CI and that review complete.

Local validation on the PR #318 worktree passed: Node suite 165/165; site validation checked 516 source/document files and 134 HTML pages; `git diff --check` passed. The Deno transport tests did not run. A separate production health request also failed before reaching the site because the production hostname did not resolve; this is a network/DNS limitation, not evidence that production is healthy or unhealthy.

The refreshed list of open PRs still includes the source-rights/importer/attestation work (#90, #117, #122, #124, #142, #199, #206, #240). Several have stale non-`main` bases: #122 is based on `security/past-completion-attestation-vectors`, #124 on `fix/scheduled-source-rights-preflight`, #142 on `security/run-binding-regression-and-ci`, and #199 on `fix/grantsgov-field-scope-on-atomic-reservations`. Their current heads have not been merged wholesale; each needs clean reconstruction against current `main` and its own required checks/review before integration.

PR #206 was reconstructed without wholesale stale-branch replay. Its head is now `4e1f5b2eccaaeccb17cddce0be9b661e36f48dbc`, based on current `main`; GitHub reports it mergeable rather than conflicting. The reconstruction preserves current source-rights and lease behavior and adds only the missing array-shaped payload rejection and redacted failure summaries. Targeted reconstruction validation passed: **166 Node tests**, site validation, and Deno type-check; exact-head GitHub workflows and an independent review of the rebuilt head still need completion before merge.

### Current release decision and blockers

**Velora is not production-ready.** The directly evidenced blockers in this continuation are:

1. **Vercel owner:** verify both projects' repository/root configuration and update the ignored-build-step command as described above; then obtain READY previews for the exact PR heads and run smoke tests. Evidence required: deployment records with READY state, matching Git SHA, preview URL, and passing health/smoke checks. Current evidence is canceled previews and DNS failures.
2. **Repository maintainer:** approve the `action_required` workflows on the latest PR heads under repository policy. Evidence required: completed exact-head CI runs, including the Deno TLS and transport tests on #318.
3. **`velora-security-reviewers` team:** submit the requested independent reviews on #318 and #319 and resolve any findings. Review requests exist; submitted reviews do not.
4. **Supabase/project owner:** provide authorized read-only production catalog/migration/function inventory and a production-equivalent staging rehearsal. Migration provenance and deployed-function parity remain unverified; do not replay legacy migrations.
5. **Product/release owner:** preserve human authorization for legal declarations, contracts, signatures, spending, outbound communications, and production release; successful staging and monitoring/recovery evidence remain required.

No paid service, production secret, database migration, production worker, live payment, email, application submission, or deployment was activated or modified in this continuation.

## Authoritative live refresh — 1 January 2027

### Repository state

- The authoritative `main` branch is aligned with `origin/main` at
  `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f`.
- The worktree is clean.
- Static validation passed: 512 source/document files and 134 HTML pages.
- The complete Node contract suite passed: 165 tests passed, 0 failed, 0 skipped.
- The latest main commit is merge commit
  `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f`,
  `Merge pull request #317 from velora-intelligence-org/reconcile/email-route-tests`.

### GitHub evidence

- Main source validation run
  [`53177792051`](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53177792051)
  passed.
- Main website health run
  [`53177791946`](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53177791946)
  passed.
- Main GitHub Pages deployment run
  [`53177792035`](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53177792035)
  passed.
- Repository secret-scanning reports no open alerts.
- Code-scanning is not configured or has no analysis for `main`; no CodeQL result is claimed.

### Open pull-request disposition

- PR #318, pinned HTTPS/source destination security work, remains open and is waiting for exact-head independent security review and workflow approval.
- PR #319, Paystack Vault fixture isolation, remains open and is waiting for exact-head review.
- PR #321 is the consolidated documentation report; it remains open and is not release evidence.
- Stale and stacked source-rights, importer, provider-authorisation, and Paystack branches remain open for focused current-main reconstruction. Their historical approvals do not replace exact-head CI or independent review.

No stale branch was wholesale merged, no branch protection rule was bypassed, and no production action was taken.

### External access and live runtime

- This session has no authenticated Supabase CLI access. Supabase database,
  migration ledger, ACL, RLS, trigger, Edge Function, Vault, storage, and
  scheduled-job parity therefore remain **blocked externally**.
- This session has no authenticated Vercel deployment access and no usable
  production deployment inventory. Canonical URL DNS resolution failed in the
  execution environment, so live HTTP smoke tests and exact deployed SHA
  verification could not be completed here.
- Grants.gov, Paystack sandbox, Gmail test fixtures, Shopify test mode, provider
  route authorisations, and browser-provider staging remain unverified or
  externally blocked.
- No migration, Edge Function deployment, worker activation, email send,
  payment, application submission, receipt creation, billing change, or domain
  change was performed.

### Continued verification — 1 January 2027

- Docker is available and disposable PostgreSQL 17.12 containers were started
  successfully.
- PostgreSQL 17 fixtures passed for opportunity verification write guards,
  Paystack receipt writing, portal capture and confirmation, action approval
  audit hardening, SECURITY DEFINER heartbeat ownership, manual revenue owner
  RPC, receipt candidate integrity, source-ingestion reservations, submission
  synchronization, source-run recorder ACL, Paystack webhook trust boundaries,
  and public-schema permission boundaries.
- The complete current Node contract suite passed again: 165 tests passed,
  0 failed, 0 cancelled, and 0 skipped.
- Static validation passed again: 512 source/document files and 134 HTML pages.
- Deno test execution was blocked by unavailable DNS resolution for JSR/npm
  dependencies in this environment. Those tests are not reported as passed.
- PR #318 exact head `6129c0f4a4141248e9c387bc8db9a5720fc9f478` remains outside
  the independent security-review submission. Its local security review found
  no critical or high vulnerabilities. Requested team
  `velora-security-reviewers` remains unsubmitted.
- The same PR remains at exact-head workflow conclusions of `action_required`.
  No workflow approval or security requirement was bypassed.

**Final live decision: NOT PRODUCTION READY.**

## Consolidated final report — 1 January 2027

### Executive decision

**NOT PRODUCTION READY — one or more acceptance criteria remain unmet.**

This is the authoritative repository-state decision. Repository implementation and offline/isolated testing have progressed, but exact GitHub workflow approval, independent security review, production Supabase parity, production Vercel deployment identity, migration provenance, and provider staging/release authorization remain external blockers.

### Repository and commit state

| Item | Final value |
|---|---|
| Repository | `velora-intelligence-org/velora-intelligence-site` |
| Primary branch | `main` |
| Final main SHA | `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f` |
| Main commit | `Merge pull request #317 from velora-intelligence-org/reconcile/email-route-tests` |
| Current PR count (22:30 UTC API refresh) | 303 total: 23 open, 170 merged, 110 closed unmerged |
| Worktree | Main is clean; this report update is on PR #321 |
| Migrations | 61 repository migration files |
| Edge Functions | 62 `index.ts` entry points |
| SQL tests | 27 repository SQL test files |
| Workflows | 12 workflow files |

### Original priority PR disposition

| PR | Final disposition | Evidence and reason |
|---|---|---|
| #98 | Open, not merge-ready | Paystack revenue work remains divergent and critically dependent on independent review, exact deployed trigger/Vault behavior, and production-equivalent staging. |
| #122 | Open, draft, stacked | TED/World Bank signing work has not been reconstructed as a current-main merge. |
| #124 | Open, divergent | CanadaBuys rights preflight work remains based on a pre-current-main stack. |
| #142 | Open, divergent | Source-run successful-run immutability overlaps newer source-run work and is not reconstructed onto a unique current-main branch. |
| #148 | Open, divergent | Provider authorization is source-controlled at an old head, but exact current-main reconstruction and independent review remain incomplete. |
| #150 | Open, divergent | Pinned transport is newly reconstructed as PR #318 against current main; the original remains open to avoid duplicate merge. |
| #240 | Open, review-required | Production candidate is large and overlapping; not merged while review/CI gates remain unresolved. |
| #312 | Closed, superseded | Closed in favor of focused World Bank work. |
| #316 | Merged | Merged as `a27e6127425a64027343e12d64427c29d6069192`; exact-head CI passed and staging was skipped. |
| #317 | Merged | Merged as `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f`; email route tests passed. |

### Current open PR disposition

Live GitHub API inventory at 22:30 UTC returned the 23 open PRs below. Base SHAs are compared with current `main` `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f`; non-current or stacked bases require reconstruction/rebase before acceptance. This is a state inventory, not a claim that every diff received a fresh full review.

| PR | Head SHA | Base ref @ SHA | Current disposition |
|---|---|---|---|
| #322 | `03961bae73be1458168c4b27ceff87449ebb1c4e` | `main` @ `eaeacc23...` | Exact-current-main Vercel skip fix; CI `action_required`, both previews canceled pending project setting. |
| #321 | `aac5a1bd3354b4da02b6b77ba8d3b0e129b00c38` | `main` @ `eaeacc23...` | Exact-current-main report; CI `action_required`, both previews canceled. |
| #319 | `73adb30cce39f92e09a4dc23a9ee4267dc3ab3a1` | `main` @ `eaeacc23...` | Exact-current-main Paystack fixture; CI `action_required`, both previews canceled. |
| #318 | `6129c0f4a4141248e9c387bc8db9a5720fc9f478` | `main` @ `eaeacc23...` | Exact-current-main transport; CI `action_required`, both previews canceled; formal team security review pending. |
| #240 | `27d5780f89069fe2a59741e694cc351b5a6bb8b1` | `main` @ `033a7a1...` | Stale base; large production candidate requires scoped reconstruction and current-head review. |
| #206 | `b66dc89a1ca8af56a0ffc18a5047b237f27d813c` | `main` @ `033a7a1...` | Stale base; reconstruct targeted redaction changes if still unique. |
| #199 | `3b58c39773dd2bc0d4db945696c830a88ac9c713` | `fix/grantsgov-field-scope-on-atomic-reservations` @ `ca0e93e...` | Stacked base; reconstruct required rights/worker changes onto current main. |
| #193 | `7c74de5a148faa763f1de56bd35fae17a4ac1970` | `main` @ `033a7a1...` | Stale base; reconcile only if deployed/source drift remains. |
| #178 | `d700e6db45ae2d045551162d448ea3ac55d44934` | `feat/velora-ai-trusted-revenue-context` @ `f80f771...` | Stacked base; preserve accepted-scope evidence behavior and reconstruct. |
| #170 | `0bac63370034a3d2b581354b4be88e942715463f` | `main` @ `033a7a1...` | Stale base; geography provenance needs current-main review. |
| #167 | `f8502de9dc44161ba94f8a30df735dbd0a720697` | `main` @ `033a7a1...` | Stale base; lifecycle specialists require current-main review and tests. |
| #148 | `3d27c8d02b38fbc2572c3c57aefd76751301d5d3` | `main` @ `033a7a1...` | Stale base; exact-provider authorization needs current-main reconstruction and formal review. |
| #142 | `662db78f902e83f3d6c29f3363a81166c107f02c` | `security/run-binding-regression-and-ci` @ `1b4bcd1...` | Stacked base; reconstruct source-run binding/immutability changes. |
| #124 | `7dd7bf68c66c0a14f3de820f0928b5233fca1265` | `fix/scheduled-source-rights-preflight` @ `d9cf9c3...` | Stacked base; reconstruct CanadaBuys/verifier rights gates. |
| #122 | `c06ba7c69b37495d21d1c1febd2bd6a4333bb202` | `security/past-completion-attestation-vectors` @ `de76055...` | Draft/stacked; signing work requires current-main reconstruction and formal review. |
| #117 | `bffef0372cfe8a23aa52b011cf03bd01afad06f9` | `main` @ `033a7a1...` | Stale base; preserve provenance separation only if not already superseded. |
| #102 | `9b59bb96d5acbfc2a73c3295dbc2da988aaab6c0` | `feature/global-funding-source-registry` @ `80ffdcb...` | Draft/stacked; reconcile with live coverage framework before reconstruction. |
| #101 | `898c667aa77cc2ed28f91f7504f229536a3ac398` | `main` @ `033a7a1...` | Draft/stale; reconcile with current registry before any merge. |
| #98 | `d0c0bc65d0f408d1f8982cb8b36f7977f42a7d83` | `main` @ `977bf603...` | Stale base; Paystack/revenue trust work requires current-main rebase and independent security review. |
| #91 | `2d55316db93cd0a7c092fd2fc34455e3f7cd54de` | `main` @ `977bf603...` | Draft/stale; autonomous application controls require current-main reconstruction/review. |
| #90 | `68d66b34eca90b8b7ad31611b658c0f3ebbb9a51` | `main` @ `977bf603...` | Draft/stale; rights gate work requires comparison with current importer controls. |
| #88 | `4214a8d0cffbdf0ea4f56c17e88d1dea8399297e` | `main` @ `977bf603...` | Draft/stale; truthful preparation hardening requires current-main reconstruction. |
| #7 | `1df78b2861c3dbe85fcea07df7dbe343b4daf110` | `main` @ `2061e33...` | Stale base; desktop-agent change requires platform-specific test/review before reconsideration. |

The 170 historical merged PRs are dispositioned as merged; no claim is made that each historical merge implies production deployment or provider activation.

### Conflict files and resolutions

| Change | Conflict state | Resolution |
|---|---|---|
| PR #318 SSRF fix | No conflict against current `main` at branch creation; 8 files changed | Reconstructed pinned transport and destination policy only, then wired the two active source-fetch endpoints. |
| PR #319 Paystack fixture | No merge conflict with current `main` | Fixture-only correction; migration behavior unchanged. |
| PR #321 report refresh | No merge conflict with current `main` | Documentation-only evidence refresh. |
| PR #322 ignored-build-step repair | No merge conflict with current `main` | Repository-side path-aware replacement and tests; activation requires the external project settings update. |
| Existing open PR stacks | DIRTY/UNSTABLE or stacked bases | Not merged or reconstructed by blind GitHub merge; requires per-PR replay against current `main`, exact-head CI, and independent review. |

No branch was force-reset, rebased destructively, or deleted.

### Canonical implementation dependency graph

1. Static frontend and Vercel/GitHub Pages origins → exact-origin CORS and authenticated Supabase clients.
2. Supabase Edge Functions → service-role isolation, organization membership, and RPC boundaries.
3. Opportunity discovery/import → source registry rights → atomic ingestion reservation → source-run recorder → current-status verifier.
4. Opportunity preparation → fresh verified-open gate → application provider authorization → human-ready draft.
5. Submission case → creator-scoped membership → provider route verification → human authorization → browser handoff → receipt evidence.
6. Browser extension → exact HTTPS host, per-site permission, explicit final submission, and unverified receipt candidates.
7. Paystack initialize/verify/webhook → isolated HMAC/Vault/verifier role → idempotent event processing → verified ledger receipt only.
8. Revenue dashboards → verified receipt read RPC; never infer collected cash from pending transactions, references, URLs, or manual entries.
9. Gmail OAuth/outbound sender → pause guard, immutable approval, suppression, atomic reconciliation, uncertain-send review.
10. Shopify/commerce → OAuth/Vault/merchant authorization → order/fulfilment reconciliation → digital delivery.

### Exact commits and SHAs

| Work | Commit / SHA | Result |
|---|---|---|
| Current main | `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f` | Repository baseline |
| PR #318 head | `6129c0f4a4141248e9c387bc8db9a5720fc9f478` | Open, not merged |
| PR #319 head | `73adb30cce39f92e09a4dc23a9ee4267dc3ab3a1` | Open, not merged |
| PR #321 head | `aac5a1bd3354b4da02b6b77ba8d3b0e129b00c38` | Open, not merged |
| PR #322 head | `03961bae73be1458168c4b27ceff87449ebb1c4e` | Open, not merged |
| PR #316 merge | `a27e6127425a64027343e12d64427c29d6069192` | Merged |
| PR #317 merge | `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f` | Merged |

### Exact test results

| Test | Result | Evidence |
|---|---|---|
| Full Node contract suite | 165 passed, 0 failed | Local `node --test tools/test-*.mjs` |
| Focused Paystack Node suite | 17 passed, 0 failed | Local contract suite |
| Site validation | Passed | 512 source/document files and 134 HTML pages |
| Opportunity write guards | Passed | PostgreSQL 17, three clean databases |
| Paystack webhook trust boundary | Passed | PostgreSQL 17 with disposable Supabase-style Vault/authenticator shim |
| Paystack receipt writer | Passed | Disposable PostgreSQL 17 fixture |
| Portal capture/confirmation | Passed | Disposable PostgreSQL 17 fixture |
| Public-schema privileges and defaults | Passed | Exact setup/migration/test sequence |
| Security-definer heartbeat ownership | Passed | Disposable PostgreSQL 17 fixture |
| Source-run recorder ACL | Passed | Disposable PostgreSQL 17 fixture |
| Fresh-status preparation/requeue | Passed | Disposable PostgreSQL 17 fixture |
| Submission route verification | Passed | Disposable PostgreSQL 17 fixture |
| Submission sync | Passed | Disposable PostgreSQL 17 fixture |
| Heartbeat ownership | Passed | Disposable PostgreSQL 17 fixture |
| CanadaBuys atomic finalization | Passed | Disposable PostgreSQL 17 fixture |
| CanadaBuys claim recovery | Passed | Disposable PostgreSQL 17 fixture |
| Legacy scheduler pause | Passed | Disposable PostgreSQL 17 fixture |
| Manual revenue RPC | Passed | Disposable PostgreSQL 17 fixture |
| Deno pinned transport tests | Not completed locally | JSR/npm/DNS certificate resolution blocked |

### Exact workflow URLs

- Main source validation: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53177792051
- Main website health: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53177791946
- PR #318 source validation: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53190864566
- PR #318 action approval: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53190864579
- PR #318 public schema: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53190864561
- PR #318 Grants staging: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53190864620
- PR #319 source validation: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53194465087
- PR #319 public schema: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53194465031
- PR #319 Grants staging: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53194465139
- PR #321 source validation: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53207312152
- PR #321 public schema: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53207312141
- PR #321 Grants staging: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53207312275
- PR #322 source validation: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53209582810
- PR #322 public schema: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53209582790
- PR #322 Grants staging: https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/53209582865

PR #318, #319, #321 and #322 exact-head workflows concluded `action_required`; PR #320 exact-head source, public-schema and Grants.gov workflows failed before it was closed. None is reported as passing. No workflow was bypassed.

### Independent security review

The current `main` still has a **medium-severity SSRF gap** in `supabase/functions/velora-opportunity-source-verifier/index.ts`: it fetches stored HTTPS URLs without pinning the resolved address. PR #318 adds pinned transport/destination checks and wires the verifier, but it is unmerged. A local review of that PR found no critical/high issue in the patch; it did not demonstrate TLS hostname validation or redirect rejection end to end. The requested `velora-security-reviewers` team has not submitted a formal review. Keep this release blocker open until those tests, exact-head CI, and formal review pass.

### Database and Edge Function parity

| Area | Evidence | Disposition |
|---|---|---|
| Repository migrations | 61 migration files; isolated PostgreSQL 17 fixtures pass critical boundaries | Source present; production ledger not reconciled |
| Repository Edge Functions | 62 entry points; source-contract and focused Node/Deno tests exist | Source present; production deployed versions not inventoried |
| Migration provenance | Repository migration history cannot reconstruct production ledger alone | Blocked externally |
| Production schema/RLS/triggers/RPCs | No authorized production catalog access | Not verified |
| Deployed Edge Function parity | No authorized production inventory/version access | Not verified |
| Scheduler/cron ownership | No authorized production schedule inspection | Not verified |
| Backup/restore and rollback | No fresh restore rehearsal | Not verified |

No production migration or Edge Function deployment was performed.

### Production deployment evidence

Current GitHub commit-status API records both project contexts as `success`, but their descriptions explicitly say “Canceled by Ignored Build Step.” Those contexts do not represent successful deployments. For PR #318, the deployment URLs are `https://vercel.com/odorhenry64-5242/velora-intelligence-site/21fQAMwTpghmu8TkuyT8MAzwxNCd` and `https://vercel.com/odorhenry64-5242/velora-intelligence-site-org/8jaKg2Pgii7WLvqvVKUCcjm2ZxoJ`; PR #319 and #321/#322 have the same canceled state in each project. No preview reached READY and no preview smoke test could be run.

The Vercel settings UI/API could not be reached because Vercel DNS resolution fails in this environment, and no Vercel CLI authentication is configured. Prior repository evidence recorded the old ignored-build-step command as `if [ "$VERCEL_ENV" = "production" ]; then exit 1; else exit 0; fi`; it skips all non-production builds. The exact live setting and project root/repository configuration could not be re-read, so this historic command is not asserted as the present setting.

PR #322 (`03961bae73be1458168c4b27ceff87449ebb1c4e`) adds a replacement command at `tools/vercel-ignore-build-step.sh` and a regression test. The command proposed for both project settings is `sh tools/vercel-ignore-build-step.sh`; it proceeds with a build for production, all relevant preview changes, and missing Git metadata, and skips only verified docs-only non-production diffs. The change is not active until the project owner confirms both projects’ linked repository/root settings and updates **Settings → Build and Deployment → Ignored Build Step**. Do not mark the Vercel blocker cleared until the exact PR head reaches READY in each applicable project and smoke tests pass. No production deployment or domain change was made.

Main GitHub Pages/source validation/health workflows passed against exact SHA `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f` (runs `53177792035`, `53177792051`, and `53177791946`). The main source-validation run has eight successful jobs. Its log reports 512 source/document files and 134 HTML pages. The separate local Node suite reports 165/165 passing; those local results are not described as GitHub CI.

The GitHub secret-scanning alert endpoint returned 403 to this session, so current repository alerts could not be refreshed. The code-scanning endpoint returned 404 (“no analysis found”). Local site validation's obvious-secret scan passed; it is not a substitute for repository secret scanning or CodeQL.

No production Vercel deployment, production domain change, or paid Vercel action was performed.

### Payment and revenue readiness

Repository source and isolated PostgreSQL/Node fixtures support signed Paystack webhook replay protection and verified receipt authority. Actual deployed trigger/RPC parity, Supabase Vault secret presence, live/test separation, Paystack sandbox, order binding against production schema, refunds/reversals/disputes, and reconciled collected revenue remain unverified.

No real charge, refund, transfer, or purchase was performed.

### Application and opportunity readiness

The source controls fresh-status verification, provider authorization, human review, route verification, receipt candidates, and uncertain outcomes. These remain not production-ready until exact production schema/function parity, independent route/receipt evidence, staging application-provider forms, and explicit user authorization are demonstrated.

No real application was submitted.

### Email and commerce readiness

Email automation remains fail-closed and disabled. OAuth, suppression, reconciliation, and no-send safeguards are source-controlled but not production-proven. Shopify/commerce source requires test-merchant OAuth, Vault, order reconciliation, fulfilment, and delivery verification.

No live email, outreach, negotiation, purchase, or merchant action was performed.

### Outstanding blockers

| Blocker | Responsible party | Next action |
|---|---|---|
| Vercel preview ignored-build-step setting | Vercel project owner | Confirm repository/root settings for both projects; set Ignored Build Step to `sh tools/vercel-ignore-build-step.sh`; trigger/retry exact PR heads; provide READY deployment IDs/URLs and passing smoke evidence. Do not disable SSO or other protections. |
| PR #318/#319/#321/#322 GitHub workflow approval | Repository maintainer | Approve exact workflow runs under repository policy; do not bypass or weaken checks |
| Independent security review | `velora-security-reviewers` / repository maintainers | Submit formal review for PR #318 and critical database/payment/application changes |
| Production Vercel access | Vercel project/account owner | Provide read-only deployment/settings inventory and verify canonical alias and exact deployed SHA |
| Production Supabase access | Supabase project owner | Provide read-only catalog access and explicitly approved staging-equivalent project |
| Migration provenance | Database maintainers | Recover ledger history and rehearse migration/rollback on staging |
| Grants.gov staging | Grants.gov/provider or network owner | Restore permitted staging connectivity and rerun exact-identity tests |
| Paystack/commerce staging | Repository owner plus Paystack/Shopify | Run provider sandbox test mode only after reviewed migration/function deployment |
| Email staging | Repository owner/provider | Validate OAuth, pagination, suppression and no-send controls with test fixtures |
| End-to-end platform staging | Repository owner/release team | Run authenticated tenant, application, receipt, browser, email, Shopify and recovery tests |
| Explicit release authorization | Production owner | Authorize migrations, function deployment, schedulers and domain changes separately |

### Final readiness decision

**NOT PRODUCTION READY — all acceptance criteria are not demonstrably satisfied.**


## Exact-head refresh — 2 January 2027, 06:15 UTC

This section supersedes earlier PR #206 and Vercel statements where they conflict.

### PR #206 current-main reconstruction

PR #206 remains open and mergeable, targeting `main` at `eaeacc23e054e28ca915cf0fbb724aa3ceec7c9f`. Its current head is `a3c77405e93305dc033677b8ee448b2c0eb4aba0`. The branch rejects array-shaped Grants.gov detail payloads, exposes only bounded error categories, and no longer includes source-record identifiers in returned or persisted error samples. A focused regression assertion checks that identifiers are not added to error samples.

Exact-head GitHub Actions now show **Velora source validation: success** and **Public schema permission boundary tests: success**. The **Grants.gov official staging contract was skipped**, so this head has not passed that provider contract. Existing PR #206 review submissions include approvals, but the latest recorded approval predates this 2 January head; the requested `velora-security-reviewers` review remains outstanding for the current head. Both Vercel project deployments for this exact SHA were canceled by Ignored Build Step. Thus the PR is not cleared for merge or deployment.

### Current Vercel check for PR #206

| Project | Exact SHA deployment | State |
|---|---|---|
| `velora-intelligence-site` | `dpl_MUd9CCEpATnTWJtjabZCZyUnUiFa` | CANCELED by Ignored Build Step |
| `velora-intelligence-site-org` | `dpl_dtUaP5FCBrGPwLRM6V8PjqqcaAw4` | CANCELED by Ignored Build Step |

The associated GitHub status contexts report `success` while their descriptions explicitly say `Canceled by Ignored Build Step`. This is not a successful preview build. The current Vercel project inventory still reports `live: false` for both projects; the project configuration and production deployment identity remain unverified. No Vercel project setting or production deployment was changed.

### Remaining exact-head gates

- PR #318: four exact-head GitHub Actions runs remain `action_required`; no submitted formal security-team review is recorded.
- PR #319: remains open and mergeable; its latest commit has no associated pull-request workflow runs returned by the exact-SHA query. The previously reported disposable PostgreSQL 17 fixture and Node contract results are local evidence, not a current GitHub CI pass. No submitted formal security-team review is recorded.
- PR #321: report-only work; its earlier exact-head runs were `action_required`, and its Vercel previews were canceled. This report update is not a release gate pass.
- PR #322: exact-head workflows remain `action_required`; its Vercel previews were canceled. The ignored-build replacement is not active in either project until the owner updates project settings.
- PR #206: source validation and public-schema permission tests passed on the current head; Grants.gov staging was skipped; current-head independent review and READY previews remain outstanding.

No PR was merged, no workflow approval gate was bypassed, and no production migration, deployment, email, payment, application submission, or outreach was performed. **Release decision remains NOT PRODUCTION READY.**


## Post-merge production deployment refresh — 2 January 2027, 06:14 UTC

PR #206 was merged by the repository's review/merge process. The resulting current `main` head is `8c481b015703add43af010df05dec58b583ff28b` (merge commit for PR #206). The Grants.gov detail importer on `main` now rejects array-shaped payloads, emits bounded redacted error categories, and omits source-record identifiers from error samples. Its focused regression test is present in the main branch.

### Exact-main Vercel production deployments

Both Vercel projects have now produced **READY production deployments** from the exact current-main SHA above:

| Project | Deployment | State | Production aliases |
|---|---|---|---|
| `velora-intelligence-site` | `dpl_BDCeHQpo2Mpa6xJyJbZhZNFkyn8b` | READY / production | `velora-intelligence-site.vercel.app` |
| `velora-intelligence-site-org` | `dpl_oeYEgVpxjYnMRue3tNuGCNVin7VR` | READY / production | `velora-intelligence-site-org.vercel.app` |

The Vercel status contexts on this exact main SHA both say “Deployment has completed.” This supersedes earlier statements that no current-main Vercel deployment was available. It does **not** make the earlier PR previews READY: the separate preview deployments for #318, #319, #321 and #322 remain canceled by Ignored Build Step. The deployment record proves Vercel marked these production deployments READY and assigned the listed aliases; it does not by itself prove all authenticated application journeys or backend workflows.

### Exact-main GitHub checks

- Website health check run `53258693551`: success. Its job completed HTML validation, checked Vercel production pages, and verified Gmail OAuth and Paystack browser-origin/authentication gates.
- GitHub Pages deploy run `53258693507`: success.
- Velora source validation run `53258693619`: still in progress at the time of this refresh. Its source-validation job had completed the static checks, Deno type-checks and regression contracts; the Shopify Vault, PostgreSQL migration, Shopify OAuth E2E and remaining container jobs were still running. Do not report the full source-validation workflow as passed until the run concludes successfully.

### Remaining release blockers

The production frontend deployment is now current on the exact main SHA, but Velora is not fully production-ready. Production Supabase schema/function/migration parity and runtime authorization remain unverified; provider staging and end-to-end application submission/receipt evidence remain incomplete; email and automated submission remain disabled; independent security review and exact-head gates remain outstanding on other security-sensitive PRs. PRs #318, #319 and #322 became non-mergeable after main advanced and need clean current-main reconstruction/rebase before further review. PR #321 remains open as a documentation-only report branch and should be refreshed against the new main before merge.

No production database migration, Edge Function rollout, scheduler activation, email send, payment, application submission or outreach was performed. **Release decision remains NOT PRODUCTION READY**, notwithstanding the now-confirmed READY frontend deployments.


## Latest exact-main verification and clean PR reconstructions — 2 January 2027, 06:17 UTC

### Current-main CI completed

The exact-main source-validation workflow `53258693619` has now completed successfully. All eight jobs passed: source validation, Shopify Vault runtime, PostgreSQL migration tests, CanadaBuys migration tests, Shopify migration, portal-capture PostgreSQL 17, Shopify OAuth E2E, and Paystack receipt PostgreSQL 17. The exact-main website health check `53258693551` and GitHub Pages deployment `53258693507` also passed. This is repository and frontend health evidence; it does not prove production Supabase migration parity, live provider authorization, or end-to-end user transactions.

### Clean current-main security/deployment PRs

- **PR #323** — current-main replacement for stale PR #322. It adds `tools/vercel-ignore-build-step.sh`, its shell regression test, and CI integration. The test passed locally in a temporary Git repository. Exact-head CI has started; the Grants.gov staging contract is skipped by design for this change. Vercel project settings are unchanged and still require owner activation after merge.
- **PR #324** — current-main replacement for stale PR #318. It ports the pinned HTTPS transport, conservative global destination policy, transport and destination regression tests, source verifier and source health-check integration, and CI contracts. It is mergeable and has requested `velora-security-reviewers` review. Exact-head CI has started; do not merge until all checks pass and independent security review is complete.
- **PR #325** — current-main replacement for stale PR #319. It ports the Paystack ledger privilege revocation and fixture legacy-grant assertions. It is mergeable and has requested `velora-security-reviewers` review. Exact-head PostgreSQL/CI has started; do not apply the migration to production.

The older PRs #318, #319 and #322 are now stale/non-mergeable after main advanced. The replacement PRs above are the current review targets; no production database change or Vercel setting change has been made.

### Vercel state distinction

The exact current-main SHA `8c481b015703add43af010df05dec58b583ff28b` has READY production deployments in both projects, with the canonical production alias `velora-intelligence-site.vercel.app` assigned by the `velora-intelligence-site` deployment. The earlier preview cancellations remain a separate issue. PR previews will remain canceled until the project owner verifies project repository/root settings and installs the tested fail-open command. Do not confuse the READY main production deployments with READY PR previews.

**Release decision remains NOT PRODUCTION READY** because production backend/schema parity, source/provider verification, application submission/receipt proof, and remaining independent security gates are still incomplete. No outbound email, payment, application submission, scheduler activation, or production migration was performed.


## PR follow-up refresh — 2 January 2027, 06:18 UTC

- PR #323 exact-head applicable GitHub Actions checks have all passed; its Grants.gov staging contract is skipped. Both Vercel PR checks fail with the account-level message `Deployment rate limited — retry in 24 hours`. The tested ignore-build script cannot bypass that quota. No paid upgrade was made.
- PR #324 exact-head source validation, public-schema permissions, Shopify Vault runtime, portal-capture PG17, Paystack receipt PG17, Shopify migration, CanadaBuys migration, Shopify OAuth E2E and action-approval audit checks have passed; PostgreSQL migration test remains in progress. The Grants.gov staging contract is skipped. Its two Vercel preview checks are rate-limited.
- PR #325 first exposed a stale static assertion that still expected service_role-only ledger revocation. The production migration and fixture now correctly revoke ledger writes from `PUBLIC`, `anon`, `authenticated`, and `service_role`; the test assertion was updated to require the expanded revoke. The corrected exact head is `c7a28ee7a486fa5528020a05d44729f90af1f372`; its CI checks have been queued again. Do not merge until the rerun passes and independent review completes.
- The old PRs #318, #319 and #322 were closed as superseded by the current-main replacements #324, #325 and #323 respectively. No security or deployment work was discarded; the replacement branches retain the corresponding changes and current-head review gates.


## Verified PR merge and current-main refresh — 2 January 2027

This section supersedes the earlier "PR follow-up refresh" status above where it conflicts.

- **PR #324** merged at 06:17:11 UTC. Merge commit: `7ec887330017336107fdc767e69819fc11be0102`. Its exact-head checks completed successfully for source validation, public-schema permissions, Shopify Vault runtime, portal-capture PostgreSQL 17, Paystack receipt PostgreSQL 17, Shopify migration, CanadaBuys migration, Shopify OAuth E2E and PostgreSQL migration tests. One deploy check was cancelled while another deploy check succeeded. The merge review API records an approval by `robertjoe1`; it does not record a formal `velora-security-reviewers` team review. Do not describe that as completed independent security-team review.
- **PR #325** merged at 06:17:46 UTC. Merge commit: `947d39e6f9183761ed2a28e368939aa7bd136b2e`. All 10 applicable exact-head checks passed (the unrelated Grants.gov staging contract was skipped). The merge commit has 15 successful checks, including build/deploy and database/source validation. The review API records an approval by `robertjoe1`; it does not record a formal `velora-security-reviewers` team review.
- The current `main` head is `947d39e6f9183761ed2a28e368939aa7bd136b2e`. Its 15 GitHub check runs all completed successfully, including deploy, build, source validation, PostgreSQL migration tests, Shopify/Paystack/portal-capture validation and public-schema permission tests.
- **PR #323** remains open. Its applicable GitHub Actions checks passed, but both Vercel preview status contexts failed with the account-level `api-deployments-free-per-day` quota message (retry in 24 hours). No upgrade was made. Its tested ignored-build script is not active until the PR is merged and the project owner deliberately updates the project settings.
- **PR #326** remains open and documentation-only. Its latest Vercel preview statuses are also quota failures. Its report text still contains earlier PR statuses; this refresh records the later merges and must be included before treating the document as current.

### Release posture

The repository-level fixes and main-branch CI are progressing, but **Velora remains NOT PRODUCTION READY**. Passing repository tests and deployment workflows do not establish production Supabase schema/function parity, provider-authorised opportunity freshness, verified submission adapters, applicant-side receipts, safe activation of schedulers, or live end-to-end transactions. Email automation and application submission remain disabled pending their separate verification and authorization gates. No production database migration, Edge Function rollout, scheduler activation, email send, payment, application submission, outreach, or paid upgrade was performed as part of this refresh.


## Live continuation — 2 January 2027, 07:35 UTC

This section supersedes earlier Vercel, PR inventory, and global-coverage statements where they conflict. Repository `main` is `d1e930a60a59e9c2a8ed0725e00a2026f55392a2`.

### Exact-main GitHub validation

- Website health workflow `53266280962`: success.
- GitHub Pages deployment workflow `53266280941`: success.
- Velora source-validation workflow `53266281001`: success.
- These results validate the repository checks and Pages deployment. They do not establish Supabase schema/function parity or all authenticated production workflows.

### Vercel deployment state — read-only refresh

Two Vercel projects remain linked to the same GitHub repository:

| Project | Domain | Latest deployment | Current finding |
|---|---|---|---|
| `velora-intelligence-site` (`prj_I3GYOlLZ50ktUQ78BgRI6NOBCCdV`) | `velora-intelligence-site.vercel.app` | `dpl_FjtUDxB3q77Rhs7b17cvwLviprQE` | CANCELED; no production target |
| `velora-intelligence-site-org` (`prj_NzLmR3VOgwvPhv9CILsLqXweNz18`) | `velora-intelligence-site-org.vercel.app` | `dpl_F9YBRq2ZpNHZd9zscV6uErSU9Kud` | READY, production target, exact main SHA `d1e930a60a59e9c2a8ed0725e00a2026f55392a2` |

The canonical `.vercel.app` hostname is attached to the first project, whose latest deployment is canceled. The READY production deployment belongs to the separate `.org.vercel.app` project. Both project records currently report `live:false`. The project-detail response did not expose a verifiable root-directory value; therefore the per-project root-directory check remains outstanding.

Main-commit status contexts: the `velora-intelligence-site` project failed with the Hobby deployment-rate-limit message; the `velora-intelligence-site-org` project reported deployment completed. The tested ignored-build command from merged PR #323 is not configured in either project. Do not activate it until the root directory and intended canonical domain/project ownership are verified for both projects. No project settings, domain assignments, SSO settings, project links, or plan were changed.

### Current pull-request disposition

- PR #323 merged to main at `d1e930a...`; its exact-head source validation and public-schema permission checks passed. Its Vercel ignored-build setting is still not activated.
- PR #327 merged to main at `d1e930a...`; exact-main website health, Pages and source-validation workflows passed.
- PR #90 closed as superseded, not merged. Its exact remote-feed allowlist, registry preflight, Unicode sanitation, source-run recorder and regression coverage are present on current main; do not replay its historical migration.
- PR #101 closed as superseded, not merged. Its global coverage standard, funding-source directory and static registry were ported to current-main draft PR #328.
- PR #328 is exactly four commits ahead of main, zero behind. Its exact-head source-validation and public-schema permission workflows passed; the unrelated Grants.gov staging contract was skipped. Both Vercel preview checks are blocked by the Hobby build-rate limit. It remains draft pending review and deployment verification.
- PRs #148, #167 and #170 remain open and unmerged. #148 retains provider-attestation issuer/provenance and migration/rebase blockers; #167 retains the workspace-wide private AI-context history exposure; #170 retains the missing canonical migration dependency for `velora_country_catalog`. All three branches require selective current-main reconstruction; historical CI does not clear these issues.
- PR #326 and PR #321 were competing documentation-only updates to this same report. Both were closed as superseded after this clean current-main replacement PR #329 was created; neither was merged. Their historical branches remain available. Exact-head CI for #329 is pending in this refresh.

### Production safety and readiness

The last bounded production audit recorded that the live Paystack webhook and referral-revenue function differ materially from current repository safeguards; provider authorization attestations are absent from the inspected production schema; current application submission adapters/receipt verification are not established; and outbound email/automated submission remain disabled. These are prior audit findings, not a fresh production mutation or a claim that every table/function was re-inspected during this report refresh.

No production migration, Edge Function deployment, scheduler activation, email send, external outreach, application submission, payment, domain change, Vercel project setting change, or paid upgrade was performed.

**Readiness decision: NOT PRODUCTION READY.** The canonical Vercel hostname's latest deployment is canceled, backend production parity and provider trust boundaries remain unresolved, and external application/receipt and revenue workflows are not proven end to end.


### Additional open-branch dispositions — 2 January 2027

| PR | Current finding | Safe disposition |
|---|---|---|
| #240 | 243 ahead / 850 behind and non-mergeable. Its Grants.gov detail changes were superseded by merged #206; many other files overlap later current-main changes. | No wholesale merge. Path-by-path inventory only for any remaining unique code. |
| #199 | 38 ahead / 750 behind and non-mergeable. Current main already has the source-rights reservation helper and most restored regional importers. Its Grants.gov status worker duplicates the current bounded three-record status worker; its eligibility worker calls a queue RPC not defined in current migrations. | Preserve fail-closed behavior; reconstruct the missing queue RPC and port only genuinely missing functionality after tests. |
| #178 | 98 ahead / 858 behind. Its evidence-backed accepted-scope predicate is useful, but the branch is stacked on AI lifecycle changes and must incorporate #167's private-context history fix. Merged #177 deliberately keeps receipts reported-only. | Port the accepted-scope predicate only after privacy/RLS remediation and independent review. |
| #142 / #122 | Run-bound source-attestation migrations, shared HMAC helper, atomic finalizers and matching fixtures are absent from current main. These are one dependent stack, not independently mergeable migrations. | Select one cumulative chain and validate clean install, upgrade, rollback, importer ordering and cryptographic vectors before review. |
| #124 | 31 ahead / 841 behind. Most named restored workers are already in main; its unique generic connector has DNS-check/fetch TOCTOU, does not call its exact source-intake preflight, and ignores durable accounting errors. | Do not port as-is; redesign on pinned HTTPS transport and exact row revalidation. |
| #91 | 44 ahead / 1,052 behind. Routine auto-submit still lacks a proven provider-attestation issuer, verified adapters, and applicant-side receipt verification. | Keep human-review and all exception checkpoints; no activation. |
| #88 | 13 ahead / 1,052 behind. Provider client and draft/queue reconciliation modules are useful, but only historical exact-head CI exists. | Selective current-main port after provider retry, redirect, fallback and duplicate-draft reconciliation tests; keep preparer disabled. |
| #7 | 49 ahead / 1,316 behind. Windows desktop agent is not on main; its exact-head source-validation and desktop-agent workflows both failed. | Preserve branch history; rebuild against current queue/auth contract and pass Windows CI/security review before use. |

PR #98 was closed as superseded, not merged: its shared-service-role receipt trust model conflicts with the later fail-closed Paystack decision in #177 and ledger privilege revocation in #325. PRs #90, #101, #102, #117, #321 and #326 were also closed as superseded after their durable changes were either already on main or ported to current-main replacement PRs. Closing these branches did not delete their Git history.

These dispositions are code/repository comparisons only. They do not establish production deployment or provider permission. No scheduled worker, source connector, preparer, desktop agent or auto-submit path was activated.
