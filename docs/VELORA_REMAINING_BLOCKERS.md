# Velora remaining blockers

**Updated:** 1 January 2027  
**Baseline:** `main` at `2a8a196f050d570c2845a12c1d1d15308c0ab566`

These are verified or unverified release blockers, not claims that a provider or production workflow has failed. No production changes are authorized by this register.

## User-, account-, or provider-only actions

| Blocker | Evidence | Required action | Responsible party |
|---|---|---|---|
| Vercel production identity and latest build | Main health run `53072583514` returned HTTP 200 for 16 canonical routes, but GitHub health does not identify the serving deployment SHA. Authenticated Vercel inventory/settings were unavailable. Recent project checks failed with `build-rate-limit`. | Provide authorized read-only Vercel project/deployment access; verify project `velora-intelligence-site`, canonical alias ownership, root/build settings, variable scopes (presence only), deployment SHA/logs, preview behavior, and exact quota reason. Do not move domains or buy a plan without authorization. | Vercel project/account owner |
| Supabase production drift | The latest repository snapshot is dated 31 Dec 2026 and reports substantial migration/function drift. No fresh authorized production catalog access was available in this pass. | Provide read-only catalog access and identify an explicitly approved production-equivalent staging project; preserve migration ledger/schema/function fingerprints before planning any migration. Do not use the empty project as staging by assumption. | Supabase project owner |
| Migration provenance | Issue #212 remains open; production ledger history cannot be reconstructed safely from the repository folder alone. | Recover immutable historical SQL artifacts and ledger evidence, map schema objects and dependencies, and rehearse the canonical sequence plus rollback on staging. | Repository/database maintainers |
| Security review | Security-sensitive ACL, Vault, payments, submission and worker boundaries still require independent review. | Request review from the authorized security reviewers after current-head implementation and tests are ready; do not merge before required approval. | Repository maintainers / `velora-security-reviewers` |
| Grants.gov staging access | PR #281's staging run `53071234408` failed with “request failed before a trustworthy response was received.” | Restore permitted official staging connectivity or obtain provider guidance; rerun exact-identity tests without weakening trust checks. | Grants.gov/provider or network owner |
| PR workflow approval and review | PR #286 source-validation run `53099252700` and public-schema permission run `53099252679` concluded `action_required` at portal implementation head `f3189baec9246caeb6286ce40ab90aea02f6e17a`; exact-head checks did not complete. The PR is review-required. Both Vercel project checks were canceled by the ignored-build-step setting, not a successful preview build. | A repository maintainer must handle workflow approval under the configured repository policy and provide the required review. Do not bypass required checks. | Repository maintainer / required reviewer |
| Release permissions | Production migrations, Supabase function deployments, scheduling and domain changes were not authorized in this session. | After all review/staging gates pass, obtain the explicit release authorization required for each production operation. | Production owner |

## Engineering and verification still required

| Area | Remaining work |
|---|---|
| Receipt verification and Paystack | Reconcile deployed webhook and verification functions, exact evidence types, order binding, ledger ACL/trigger behavior and read RPC. Build a narrow, independently reviewed writer boundary; test retries, duplicate callbacks, concurrent webhook/verify, mismatches and forged evidence in PostgreSQL 17 plus Paystack sandbox. No live charge/refund/transfer. |
| Submission execution | Enforce approval/provider authorization at claim time and database boundary; preserve task creator and tenant identity; bind heartbeats to the creator; independently verify destination receipt evidence; preserve uncertain outcomes without automatic retry. |
| Portal questions | Recover and source-control the actual schema first. Make capture atomic/idempotent, bind confirmation to applicant identity, and persist provenance. Test concurrent/replayed requests and cross-tenant denial. |
| Opportunity geography | Normalize ISO 3166 geography while preserving raw location, issuer, applicant eligibility and unknown provenance separately. Never infer eligibility from source geography. |
| Source-run accounting | Verify all caller paths and trust boundaries prevent a caller from forging source-run result counts/status. Test direct writes, RPCs, service-role callers, retries and partial failures. |
| Supplier/tender review | Reconstruct production table, role, policy, trigger and RPC definitions before designing PostgreSQL-enforced review authority. Test member/owner/admin and cross-tenant access. |
| OAuth Vault RPCs | Inventory actual SECURITY DEFINER definitions, owners, ACLs and shared service-role callers. Establish least-privilege token access without breaking legitimate OAuth flows. |
| Email release controls | Keep senders disabled. Complete durable event pagination/reconciliation, suppression and uncertain-send handling; validate OAuth owner/scopes and no-send behavior with fixtures. |
| Shopify and commerce | Complete safe OAuth/Vault/token refresh/revocation and product/order tests in a provider test environment. Do not authorize merchants or make purchases. |
| End-to-end testing | Run registration/session expiry, tenant isolation, discovery, preparation, verified-route gates, portal confirmation, uncertain submission, independent receipts, sandbox payment, email fixtures, Shopify test mode, admin/audit and desktop/mobile flows against approved staging. |
| Recovery and operations | Run backup/restore and migration rollback rehearsals; verify alerts, queue lease/retry behavior, dead-letter/reconciliation handling and incident procedures. |

## Issue disposition

All 19 currently open findings remain open until their own acceptance criteria are evidenced:

- **Source implementation present, production verification outstanding:** #69, #161, #163, #221, #222, #223, #224, #225 and #229.
- **Still needs repository/security/test work or production-boundary reconstruction:** #74, #160, #162, #180, #183, #212, #217, #219, #227 and #231.

The current-main verifier's provider staging result, route/receipt limitations, and exact implementation status are recorded in [`VELORA_FINAL_COMPLETION_REPORT.md`](VELORA_FINAL_COMPLETION_REPORT.md). Do not close any item solely because a source file, migration, successful CI run, HTTP 200, or historical production deployment exists.

Repository GitHub secret-scanning currently reports no open alerts. Code-scanning is not configured or has no analysis for `main` (`404 no analysis found`); therefore no CodeQL result is claimed.

## Safe operating state

- Keep outbound email and auto-negotiation disabled.
- Keep automatic application submission and submission workers disabled.
- Do not enable schedulers to drain queues or override deferred tasks.
- Do not treat pending orders, references, URLs, provider acceptance, source provenance, or estimates as verified revenue, submission, delivery, or eligibility.
- Do not apply production migrations or deploy Edge Functions until exact-head review, staging evidence, rollback planning, and release authorization are complete.


## Refresh — 1 January 2027 (PR #286 exact-head checks)

- PR #286 head 77338dc47967f09231eb8684502a3eb9dadbc66c, base current main 2a8a196f050d570c2845a12c1d1d15308c0ab566.
- The prior no-job action_required runs are superseded. Exact-head source-validation run 53104758831 and public-schema permission run 53104758839 both completed successfully; all source workflow jobs passed, including Paystack and portal PostgreSQL 17 fixtures.
- The portal capture option bound is now enforced in the RPC and covered by PG17 tests. Paystack fixture seed/replay timestamp defects and NULL verification-mode validation were fixed and covered by PG17 tests.
- **Paystack remains a critical release blocker:** the current PR #286 writer RPC is executable by shared service_role and trusts caller-supplied verification metadata. The current production trigger expects owner/admin membership via auth.uid(); the PR's isolated writer role does not prove that path. The disposable fixture does not recreate the production trigger. Reconstruct the isolated verifier/HMAC/Vault architecture from PR #220 against current main, and require independent review. Do not deploy the writer migration as-is.
- velora-security-reviewers is requested on #286 but has not submitted a review.
- Canonical Vercel project/domain remain linked correctly. Latest READY production deployment is at b57ae4abf0f287dba918da8f1273fef320277d45; main is newer and not confirmed deployed. Recent Vercel status checks show build-rate-limit failures and the latest project deployment metadata is canceled. No paid upgrade or production configuration change was made.
- PR #284 is closed as duplicate; #285 remains canonical. #282 merged. #281 and #283 remain stale-base open PRs requiring safe reconstruction.
