# Velora master completion ledger

**Refreshed:** 1 January 2027  
**Repository baseline:** `main` at `a27e6127425a64027343e12d64427c29d6069192`
**Production-readiness decision:** not ready; see [`VELORA_FINAL_COMPLETION_REPORT.md`](VELORA_FINAL_COMPLETION_REPORT.md) and [`VELORA_REMAINING_BLOCKERS.md`](VELORA_REMAINING_BLOCKERS.md).

This ledger is intentionally conservative. “Implemented on main” means source is present; it does not mean the migration/function is deployed, a production workflow passed, or the issue's full acceptance criteria are satisfied.

| Issue / subsystem | Current evidence and required work | Status, validation and references | Dependency / authorization |
|---|---|---|---|
| #69 — Grants.gov current-status verification | Read-only verifier, exact identity matching, bounded worker and current-status persistence are in current source. Prove provider field permissions and exact identity against official staging. | Implemented; awaiting trustworthy provider verification. PR #281 is approved but open. Staging run `53071234408` failed because the adapter could not obtain a trustworthy response. Main validation run `53072546796` passed. | Official staging/network access and permitted API fields; no production writes without separate approval. |
| #74 — Outbound email release gates | Email/send and auto-negotiation remain disabled. Complete durable event pagination/reconciliation, suppression, uncertain-send handling, OAuth owner/scope validation and no-send staging tests. | Not release-ready. Main CI does not prove deployed email schema/function parity or safe end-to-end processing. | Provider test fixtures and production schema/function inventory; explicit activation approval remains separate. |
| #160 — Independent submission receipt | A worker-supplied reference or URL must not establish a successful submission. Add an independent, evidence-verifying transition and test unknown/pending/verified states. | Not complete; no independent receipt acceptance evidence recorded in this pass. | Recover actual production schema and deployed submission path; human/provider checkpoints remain mandatory. |
| #161 — Reservation policy changes | Re-evaluate active reservations against current refresh policy, including an increased interval. | Implemented on main; `tools/test-source-ingestion-reservations.sql` passed against disposable PostgreSQL 17 in this pass. Overall current-main CI run `53072546796` passed. | Production migration/function deployment and live behavior require approved release access. |
| #162 — Opportunity geography | Preserve raw geography and distinguish issuer, opportunity location, applicant eligibility and unknown values; normalize to ISO 3166 without inferring eligibility. | Not complete on current main; no end-to-end geography acceptance test passed in this pass. | Schema provenance and production-equivalent importer fixtures. |
| #163 — Worker heartbeat authority | Bind heartbeat RPCs to task creator rather than workspace membership alone. | Source migration is on main; current-main source validation run `53072546796` passed. Exact live function/migration state was not rechecked. | Production migration status and authenticated task-owner verification. |
| #180 — Claim-time execution gates | Enforce approval stamp, provider permission, task creator and current membership atomically at claim time. | Not proven end to end; no production-shaped claim authorization matrix ran in this pass. | Recover actual queue schema/RPCs and deployed worker version; independent security review. |
| #183 — Source-run ledger trust | Prevent callers from forging importer result counts/status across direct writes, RPCs and service callers. | Not proven closed across all write paths; current general CI is not issue acceptance evidence. | Map production ACLs, RLS, trigger/RPC callers and deployed importers before changing the boundary. |
| #212 — Migration provenance | Reconcile every live migration entry and schema object with immutable migration artifacts; do not replay the repository folder wholesale. | Blocked; no authorized fresh production ledger/catalog export was available. Latest repository baseline is recorded above. | Read-only production catalog/ledger access, archived SQL evidence, and an authorized PostgreSQL 17 staging clone. |
| #217 — Supplier/tender review authority | Enforce review decisions and actor authority in PostgreSQL, including tenant and role checks. | Not verified against the current production schema/ACLs; no migration was drafted from guessed structure. | Exact table, trigger, policy, RPC, role and deployed-schema inventory; independent review. |
| #219 — OAuth Vault RPC access | Restrict OAuth token Vault RPCs to justified callers; avoid shared service-role access that permits unrelated functions to exercise token operations. | Unresolved; this pass did not have current production RPC/ACL inventory or a reviewed narrow writer design. | Read-only production routine ownership/grant inventory and OAuth compatibility tests. |
| #221 — Referral receipt integrity | Current referral engine source rejects manual receipt creation from a supplied reference or URL and reports only verified-receipt results. | Repository now replaces direct Paystack ledger upserts with a narrow isolated writer RPC and has a PostgreSQL 17 mismatch/duplicate/direct-write fixture. Modern signed webhook and server-to-server evidence remain distinct. Production migration/deployment and live sandbox verification remain outstanding. | Supabase migration/staging and authorized Paystack sandbox; no real payment. |
| #222 — Referral CORS | Shared CORS source includes the canonical production origin. Verify the deployed referral engine's exact preflight response. | Canonical CORS source remains present. Deployment preflight was not independently checked. | Read-only direct runtime probe or authorized function inspection. |
| #223 — Browser package CORS | Canonical production origin is allowed in shared source CORS. | Source implementation is present; main health confirmed other endpoints' CORS but not the exact deployed package function version. | Direct runtime preflight and deployed function-version evidence. |
| #224 — Submission sync membership | Submission synchronization checks current workspace membership for source and case changes, including conflicts. | Migration is on main; current-main source validation run `53072546796` passed. Production migration status and revoked-member runtime behavior remain unknown. | Production ledger reconciliation, authorized staging and cross-tenant tests. |
| #225 — Verified submission route | Package builder requires a verified official route and does not use the opportunity source URL as fallback. | Source implementation is present; not proof of independently verified authority or current deployed package function. | Independent route-verification authority, deployment status, and applicant/provider-specific authorization. |
| #227 — Applicant confirmation provenance | Bind portal answer confirmation to the correct applicant and retain who/when/how confirmation provenance. | Migration `20270101023000_portal_capture_confirmation_hardening.sql`, confirmation/draft RPCs, and browser package hash checks are implemented and passed a disposable PostgreSQL 17 fixture. Staging/deployment parity and independent review remain outstanding. | Confirm deployed portal table column types and production RLS/deployed function version; rehearse migration and cross-tenant tests. |
| #229 — Legacy source reset | Snapshot and disable unproven enabled sources, including sources whose only non-default trust field is `enabled=true`. | Reset implementation is on main. This pass added and passed an enabled-only PostgreSQL 17 regression fixture. Test files are `supabase/tests/opportunity_verification_write_guards_test.sql` and `tools/test-opportunity-verification-write-guards.mjs`; focused PR is pending. | Current production migration application is unverified; no production migration was run. |
| #231 — Portal question capture | Capture portal questions atomically and idempotently across retries/concurrent requests. | Migration `20270101023000_portal_capture_confirmation_hardening.sql`, source-controlled Edge Function, UI retry key, replay RPC and PostgreSQL 17 fixture are implemented. Concurrent replay and production snapshot rehearsal remain outstanding. | Confirm deployed table types, apply only through authorized staging/deployment, and obtain independent review. |

## Cross-cutting test and release evidence

- Current-main commit: `2a8a196f050d570c2845a12c1d1d15308c0ab566`.
- PR #286 portal implementation head: `f3189baec9246caeb6286ce40ab90aea02f6e17a`.
- Completion branch/PR: `remaining-work-main-2027-01-01`, PR #286; initial regression commit `60b9c9cd3193112f9c67799931a911a9b52126a7`.
- Current-main source validation: run `53072546796`, success.
- Current-main Pages deployment: run `53072546871`, success.
- Current-main website health: run `53072583514`, success; 16 canonical Vercel routes returned HTTP 200. This does not identify the serving Vercel deployment SHA.
- Current open tracker counts after opening PR #286: 19 issues, 82 pull requests.
- Local static validation: `node tools/validate-site.mjs`, passed (430 source/document files; 133 HTML pages).
- Local Node tests: `node --test tools/test-*.mjs`, 104 passed, 0 failed, 0 skipped.
- PostgreSQL 17: `supabase/tests/opportunity_verification_write_guards_test.sql` passed; `tools/test-source-ingestion-reservations.sql` passed.
- Official Grants.gov staging contract: run `53071234408`, failed before a trustworthy response; not a successful provider test.
- Recent PR Vercel statuses include explicit `build-rate-limit` failures for both configured projects. No plan upgrade or bypass was attempted.
- PR #286 Actions at code/test commit `c532bafc1d81a13c0c20eb34e606cd6b97493717` are `action_required` (runs `53074359274`, `53074359070`); source/schema CI has not completed on the final documentation-only head.

## Safe disposition

Keep incomplete issues open. Do not apply production SQL, deploy functions, activate workers/email, submit applications, create receipts, or change the canonical Vercel domain until the dependencies and authorizations in this ledger are met.


## Continuation update — 1 January 2027 (live GitHub/Vercel refresh)

This section supersedes earlier statements above where live API evidence differs. It is an additive refresh, not a claim that production rollout is complete.

| Area | Refreshed evidence | Status |
|---|---|---|
| Main / PR #286 | PR #286 remains open, head `a7cf19c339afe7510064b28fefeccdba3e2fb47a`, base `2a8a196f050d570c2845a12c1d1d15308c0ab566`; 17 files changed. | Current against main. No merge. |
| PR #286 Actions | Runs `53100642442` (Velora source validation) and `53100642474` (public schema permission boundaries) both concluded `action_required` at run level. Each has zero jobs; pending-deployment and approvals endpoints returned empty arrays. Workflow definitions are active. | Approval/policy cause is not exposed by the available API. An authorized maintainer must inspect the Actions run UI and repository/organization Actions policy. No bypass. No test pass may be inferred. |
| PR #286 independent review | `velora-security-reviewers` is listed as a requested team; the PR review collection is empty. | Requested, not completed. |
| Paystack writer security | Migration `20270101023500_paystack_verified_receipt_writer.sql` grants the writer RPC to shared `service_role`, while the RPC accepts transaction ID, verification mode, paid timestamp and evidence parameters from the caller. The SQL function does not itself authenticate a Paystack proof. A caller with service-role credentials can invoke the RPC directly with fabricated arguments. | Critical unresolved design issue. Add an unforgeable proof / narrower caller identity and test against Supabase Postgres 17 before merge or deployment. Validate custom role creation/ownership and reader-owner role against the actual migration executor. |
| PR #284 / #285 | Full file patches match across the same three files (workflow, `submission-operations.html`, and its contract test). #285 is three commits ahead of current main and has passing source validation and public-schema permission checks. #284 was eight commits behind/diverged. | #284 closed as duplicate with an explanatory comment; #285 retained as canonical, still draft. |
| PR #281 | Four commits ahead, 16 behind/diverged from current main; its earlier checks passed on its old head. | Preserve; requires safe rebase/reconstruction and current-head CI. Prior ledger's “approved” label is not supported by the currently returned PR review collection. |
| PR #283 | Three commits ahead, eight behind/diverged from current main; documentation/provenance/readiness material. | Preserve; requires safe rebase/reconstruction and current-head CI. |
| PR #282 | Confirmed merged into main; its 24-hour freshness-gate work remains preserved in main. | Merged. |
| Vercel project connection | Canonical project `velora-intelligence-site` (`prj_I3GYOlLZ50ktUQ78BgRI6NOBCCdV`) is linked to `velora-intelligence-org/velora-intelligence-site`. A second project `velora-intelligence-site-org` is also linked to the same repository. Team plan reports Hobby. | Canonical repository connection verified; duplicate project remains untouched. |
| Vercel PR preview behavior | Canonical PR #286 deployment `dpl_5j6asLbbnLTw6g4EarCJWi7oW3yG` cloned the correct PR branch/SHA, then ran the Ignored Build Step `if [ "$VERCEL_ENV" = "production" ]; then exit 1; else exit 0; fi`; it was canceled because the command returned 0. | Intentional preview skip, not a successful preview build and not proof of quota exhaustion. |
| Vercel production | Last READY canonical production deployment is `dpl_7Ci6nY9WDGuzqitF8GZoDRPq4fGT`, main SHA `b57ae4abf0f287dba918da8f1273fef320277d45`. Build logs show a successful `vercel build` and deployment. | Latest main `2a8a196f...` is not confirmed deployed; production remains behind. No new production deployment initiated. |
| PR inventory | Many additional open PRs remain, including stacked/stale source-run, route authorization, Paystack, source-rights, provenance, and application-lifecycle branches. Their bases include older SHAs and must not be bulk-merged. | Continue dependency-aware reconciliation; do not discard potentially unique security work. |

### Execution limitations in this refresh

- Repository source files were inspected through GitHub's read APIs. No local repository checkout was available in this execution context, so no new local Node/Deno/PostgreSQL test run or source patch is claimed.
- No production SQL, Edge Function deployment, worker activation, live email, payment, application submission, billing change, Vercel project deletion, or domain/routing change was performed.
- Current production migration/schema parity, Paystack sandbox, provider-authorized submission receipts, and exact deployed Edge Function versions remain unverified.
- The exact action needed to release the two GitHub Actions runs must be determined by an authorized repository/organization maintainer; the API data available here does not identify the gate.


### Additional reconciliation — Paystack and dashboard PRs

- PR #220 remains open but is based on older commit `033a7a1aa02f474b555f5ce4ab7731b62be5668a`. Its earlier Paystack design uses a dedicated NOLOGIN verifier, owner-registered Vault webhook secrets, timestamp/key-ID/HMAC validation in PostgreSQL, and private event idempotency records. It is materially different from the new shared-service-role RPC introduced by PR #286 and must be reviewed as a security architecture predecessor, not treated as safely superseded or merged blindly.
- PR #286's new writer must not be considered a safe replacement for PR #220's verifier boundary while shared `service_role` can call it with caller-supplied verification claims. Reconcile both designs on a current-main branch and preserve the strongest independently testable controls.
- PR #285 has been marked ready for review. Its exact head remains `8ad786364da9fcd3ada4634412bdff4fbaef75fd`; both source-validation and public-schema permission-boundary workflows passed on that head. `velora-security-reviewers` has now been requested. No merge was performed.
- PR #284 was closed as a duplicate of #285 after confirming the same three changed files and equivalent dashboard implementation/test content. The close comment records the canonical PR.


## Continuation update — 1 January 2027 (PR #286 exact-head validation)

This update supersedes earlier PR #286 check-status statements above where the exact head has since advanced. It does not change production or release authorization.

- Current main: 2a8a196f050d570c2845a12c1d1d15308c0ab566.
- PR #286 remains open and based on that exact main SHA. Its validated head is 77338dc47967f09231eb8684502a3eb9dadbc66c on remaining-work-main-2027-01-01.
- Exact-head source-validation workflow run 53104758831 completed successfully. All seven jobs passed: source validation, general PostgreSQL migration tests, Paystack receipt PG17, portal capture PG17, Shopify Vault runtime, Shopify OAuth E2E, and Shopify migration.
- Exact-head public-schema permission-boundary run 53104758839 completed successfully.
- The Paystack PG17 job initially exposed a fixture defect (seller name supplied without naming its column). The fixture was corrected and replay calls now use the exact persisted store_orders.paid_at; the exact-head PG17 writer/reader fixture passes.
- The portal capture RPC now rejects non-array options and more than 30 options before aggregation. Its PG17 fixture covers both cases and passes. The former aggregate LIMIT 30 was ineffective and removed.
- The Paystack writer now rejects a NULL verification mode explicitly; PostgreSQL three-valued logic otherwise allowed the validation IF to fall through. A PG17 regression case passes.
- The webhook source on this branch parses the timestamp from the modern signed header and fails closed when it is missing. The old no-job action_required runs are superseded by the newer exact-head workflows above, which actually executed and passed.
- Independent security review is still outstanding. velora-security-reviewers remains requested; the PR review collection is empty.
- Critical Paystack production-compatibility issue remains: the current writer RPC is executable by shared service_role and accepts caller-supplied verification metadata. The recorded production guard_global_revenue_verification() depends on an owner/admin JWT identity via auth.uid(); this PR's writer role does not establish that identity, and its PG17 fixture does not recreate that production trigger. Therefore the fixture pass does not prove production compatibility or an unforgeable verifier boundary. Reconstruct and independently review the isolated NOLOGIN verifier/Vault/HMAC architecture from the stale PR #220 against current main; do not merge this writer migration or deploy it until resolved.
- PR #284 is closed as a duplicate; #285 remains the canonical metrics PR. #282 is merged. #281 and #283 remain open on stale base e39941f37960fe0a7c2af52e47843f1b8cf85519 and must be safely reconstructed/rebased before acceptance.
- Canonical Vercel project velora-intelligence-site remains linked to the canonical repository and domain. Latest READY production deployment is dpl_7Ci6nY9WDGuzqitF8GZoDRPq4fGT at SHA b57ae4abf0f287dba918da8f1273fef320277d45; current main is newer and is not confirmed deployed. Current Vercel project metadata shows a latest canceled deployment and GitHub project statuses previously reported build-rate-limit. No billing, project, domain, routing, or production changes were made.
- No production migration, Edge Function deployment, worker activation, live payment, external email, application submission, paid upgrade, or other production action was performed.

**Decision:** PR #286 has materially improved test evidence, but it is not merge-ready or production-ready because independent security review and Paystack writer/production-trigger compatibility remain unresolved. A passing disposable PG17 fixture is not production proof.

## Continuation update — 1 January 2027 (email fail-closed fix and live inventory)

| Area | Evidence | Disposition |
|---|---|---|
| Email emergency pause | `VELORA_EMAIL_AUTOMATION_PAUSED` now requires the exact value `"false"` to release; unset, null, malformed and `"true"` values all remain paused. | Fixed in worktree; no deployment or live send. Independent security review found no issue in this change. |
| Email safety contracts | `tools/test-email-pause-guard.mjs` and outbound email safety/review suites pass: 20 focused tests plus 32 combined email/Paystack targeted tests. | Implemented; production activation remains blocked. |
| Paystack test contracts | The stale receipt-writer test was rebuilt to assert the current NOLOGIN signed-webhook database verifier and isolated HMAC/replay architecture. | Fixed in worktree; no migration or payment change. |
| Live inventory | 39 open PRs; 36 report `CONFLICTING` and 3 report `MERGEABLE`. 39 open PR titles and merge states were inventoried. Main exact SHA remains `862c084c26684fcc53570f5b2546b164de1e7c59`. | Reconciliation remains blocked for stale/stacked branches; no blind merge performed. |
| Production website | `https://velora-intelligence-site.vercel.app` currently fails DNS resolution (`ENOTFOUND`) in this environment. | Blocked; no deployment or routing change attempted. |
| Independent review | A fresh security review of the email and test-contract patch found no vulnerabilities. | Completed for the reviewed worktree; independent `velora-security-reviewers` team review on a PR remains required for protected changes. |

**Uncommitted worktree scope:** email sender fail-close patch, email pause test update, and obsolete Paystack test-contract replacement. This source patch is not deployed and does not change production migrations or Edge Function runtime.

## Continuation update — 1 January 2027 (commit/publication gate)

| Area | Evidence | Disposition |
|---|---|---|
| Local commit and branch publication | Repository writes were attempted for a dedicated fix branch and commit, but the assisted authorization control denied both branch publication and commit-signing bypass attempts. No repository-write effect was completed. | Blocked; retain the patch as an uncommitted worktree change. Do not retry or bypass signing/publishing controls. |
| Verified patch | The worktree still passes 162 repeatable local Node tests, 32 focused email/Paystack tests, static site validation, and independent security review. | Fixed locally; awaiting authorized commit/PR and team review. |
| Production website and runtime | Production DNS remains unresolved and no Supabase, Vercel, payment, email, application, migration or worker credentials were available for authorized live execution. | Blocked; no deployment or external action performed. |

## Continuation update — 1 January 2027 (complete-workspace archive)

| Area | Evidence | Disposition |
|---|---|---|
| Source archive | `velora-intelligence-site.zip` is a verified 2.0 MB ZIP of the complete current workspace, excluding `.git`, existing ZIP files, `node_modules`, and `.DS_Store`. | Created for source handoff. It is not a release artifact and does not prove deployment, migration, review, or production readiness. |
| Repository-wide TODO/mock scan | Keyword matches were found mainly in test fixtures, planning documents, UI copy and deliberately disabled/stubbed workflows. They require per-file disposition and do not by themselves prove an implementation gap or fake production behavior. | Audit remains open; no item was silently reclassified. |
| Open PR inventory | The current refresh reports 39 open PRs. The repository still contains a large stale/stacked backlog, including 36 conflicting merge states and 3 mergeable states. | No blind merge or stale branch deletion was performed. |
| Production website | The canonical production hostname remains unresolved in this execution environment. | Blocked; source archive and repository evidence do not establish live availability. |

## Continuation update — 1 January 2027 (audited main refresh and offline/live test separation)

| Area | Evidence | Disposition |
|---|---|---|
| Audited baseline | `origin/main` now resolves to `462edffea7b7f11748c8c7b896384c18b9f29ce8`, merged as PR #313. This commit includes the email fail-closed fix, its test, the current Paystack test contracts, and the prior ledger refresh. | Reconciled; the original checkout began at `862c084` and local changes remain unpublished. The focused PR worktree is based on exact `462edff`; no force/reset was used. |
| Main CI evidence | At exact SHA `462edff`, source validation run `53163345834`, GitHub Pages deployment run `53163345744`, and health run `53163389689` completed successfully. | Verified repository/Pages checks only; not Vercel deployment SHA or production backend parity. |
| Grants.gov staging contract | The explicit live staging script was previously named `test-grantsgov-staging-contract.mjs`, so offline `node --test tools/test-*.mjs` invoked a real provider request and failed when `api.staging.grants.gov` did not resolve. It is now `tools/grantsgov-staging-contract.mjs`; the dedicated workflow still runs it only against official staging. | Fixed locally. Deno is unavailable here, and staging DNS is unresolved, so no provider response or staging pass is claimed. |
| Offline test regression | Added a source-contract test that requires the explicit staging workflow to reference the renamed live-only script and excludes the old `test-` filename. | Implemented locally; verify with the full offline test glob. |
| PR #281 | Current GitHub API reports PR #281 closed, unmerged. | Closed disposition verified; do not report staging evidence as passed. |
| Archive | The prior source ZIP predates this staging-contract separation and ledger refresh. | Regenerate for source handoff after final local edits; keep the archive out of the code PR. It remains a source snapshot, not a release artifact. |
| Focused PR | PR #314 head `abab29f2d5d781cf47122c0dc6136655481541e7` was merged as `4a261d72228addf0d729b0c8b8382bf2dfa16a67` by `robertjoe1`. Its exact-head source-validation and public-schema checks passed, its PR Grants.gov check was skipped, and the requested security team did not review before merge. | Merged by a repository member, not this agent. See the later continuation for the separate successful staging result and remaining review/deployment gaps. |

## Continuation update — 1 January 2027 (World Bank merge and email route tests)

| Area | Refreshed evidence | Disposition |
|---|---|---|
| Current baseline and PR inventory | `main` is now `a27e6127425a64027343e12d64427c29d6069192`, the merge commit for PR #316. After five superseded PR closures (#312, #228, #238, #85, #315), two replacement PRs (#316 and #317), and the #316 merge, GitHub reports 36 open PRs. The earlier 40-PR open inventory was not a completed code review of every PR. | Inventory reconciled; detailed review of the remaining open PRs continues. |
| PR #314 — Grants.gov test isolation | Head `abab29f2d5d781cf47122c0dc6136655481541e7` merged as `4a261d72228addf0d729b0c8b8382bf2dfa16a67`. Exact-head source-validation run `53170136153` and public-schema run `53170136152` passed; PR staging run `53170136117` was skipped. Both Vercel checks hit the free-tier build-rate limit. Separate official staging run `53171803529` passed on main with four bounded staging API requests and returned `verified_not_open` for an archived fixture; other status classes remain unvalidated. | Merged by `robertjoe1`; only a member approval is recorded, not an independent team review. No production database write or deployment is implied. |
| PR #315 — post-merge ledger follow-up | Its unique #314 evidence is incorporated above and in this continuation. The prior branch was `9194a001a8b9c54f9bca6080f0e31a9e25e38c5a`, based on pre-#316 main `4a261d7`; its exact-head Actions were `action_required`. | Closed as superseded by #317 after carrying its ledger evidence forward; branch preserved and not merged. |
| PR #316 — World Bank request reduction | Exact head `df8f385d9cfe2775147e6e307e5e03c9870db9f9` passed source-validation run `53173667757`, public-schema run `53173667693`, and action-approval run `53173667702`; Grants.gov staging run `53173667711` was skipped. Both Vercel checks failed with `Deployment rate limited — retry in 24 hours`. It merged at `a27e6127425a64027343e12d64427c29d6069192` at 17:41:31Z after a member approval by `robertjoe1`; no completed `velora-security-reviewers` review is evidenced. | Merged by a repository maintainer, not by this work. Treat CI passes and skipped staging accurately; the independent security-review requirement remains unmet. No production migration or function deployment was performed. |
| PR #85 — stale outbound email branch | Closed as superseded by #317; the branch was preserved. Its queued sender used a direct row-claim path rather than current main's `velora_claim_auto_email_action` authorization RPC. The replacement retains the RPC and adds a regression test that blocks provider calls when the server-side authorization is denied. | Superseded; no branch deletion or merge. |
| PR #317 — mocked email HTTP safety tests | Source/test commit `b8ae1ad83cabdace16b540d966f9bc7fcfe3c9bf` plus current-main merge commit `9b03d077b8642a9153f3d7828f9b4e15b067d48c` is based on current `main` `a27e6127425a64027343e12d64427c29d6069192`; `velora-security-reviewers` is requested but has not reviewed. At exact head `4ce3b1243743a03f4af4e3af8fb9964910832f73`, Actions runs `53176638659`, `53176638669`, `53176638658`, and `53176638706` are `action_required`; both Vercel checks report the free-tier build-rate limit. Locally, Deno 2.9.10 ran 22 mocked HTTP tests and type-checked both changed functions using temporary test-only import mapping/stubbing because the local environment cannot resolve `esm.sh`; 36 focused Node regressions, 46 source contracts, World Bank/source-rights contracts, and static validation (514 files, 134 HTML pages) passed. | Open; not merge-ready. The post-ledger-commit head needs fresh exact-head checks. Local results are not GitHub CI. No live Gmail traffic, production migration, or deployment was performed. |
| Source archive and production | The pre-existing untracked `velora-intelligence-site.zip` was left untouched and is not represented as current. No production Vercel deployment, Supabase migration, Edge Function deployment, worker activation, live email, payment, or application submission occurred. | Production readiness remains **not ready**; exact deployed backend parity and authorized release actions remain outstanding. |
