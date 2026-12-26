# VELORA FINALISATION AND PRODUCTION READINESS REPORT

## Latest live audit refresh — 26 December 2026 (current verified snapshot)

### Executive decision

**NOT PRODUCTION READY.** No PR was merged, no production migration was applied, no Supabase function was deployed, no Vercel deployment was triggered, and no live email, application, payment, merchant authorization or customer contact was performed by this audit. The GitHub Pages workflow did automatically deploy main commit `c283aa669dc6b04ab4d01eca79ad24eb251e9927`; that commit only added the outbound HTTP-handler test file and did not change application runtime code.

There is no defensible overall implementation percentage yet. **0 of 18 acceptance criteria can currently be labelled fully production-verified** because realistic staging, independent review, Vercel preview from the correct repository, production migrations, rollback and end-to-end live verification remain incomplete. Branch CI evidence is recorded separately below; it is not production acceptance.

### Repository, hosting and CI baseline

- Current `main`: `c283aa669dc6b04ab4d01eca79ad24eb251e9927`. It is one commit ahead of the previously audited `977bf603ca23a3db6f5da5ac448f79ef05c1596d`; the delta is one added test file, `supabase/functions/_shared/outbound-email-route-handlers.test.ts`.
- Main commit validation passed: health check run `51911829103`, GitHub Pages deployment run `51911829146`, and source validation run `51911829187`. The Pages deployment log reports the configured URL as `https://velora-intelligence-org.github.io/velora-intelligence-site/`.
- The main `site-health.yml` still probes the legacy personal-account Pages hostname on scheduled/workflow-run events. PR #82 changes it to the actual organisation Pages URL, but its exact-head Actions run is `action_required` with no jobs; that fix is not CI-verified.
- Two Vercel projects exist and must not be conflated. The legacy project `velora-intelligence-site` (`prj_I3GYOlLZ50ktUQ78BgRI6NOBCCdV`) owns the requested production domain `velora-intelligence-site.vercel.app` but its deployment metadata points to `odorhenry002/velora-intelligence-site`; its latest production deployment inspected is READY but built from old SHA `07430895c06faffd076fbdf27052d57cd75de446`. The separate organisation-linked project `velora-intelligence-site-org` (`prj_NzLmR3VOgwvPhv9CILsLqXweNz18`) is connected to `velora-intelligence-org/velora-intelligence-site` and has the configured domain `velora-intelligence-site-org.vercel.app`. It has READY previews for old main SHA `977bf603ca23a3db6f5da5ac448f79ef05c1596d` and the readiness-report branch, but no deployment for current main SHA `c283aa669dc6b04ab4d01eca79ad24eb251e9927`. Both projects report SSO protection for all deployments except custom domains and `live:false`. The organisation preview domain is valid and must be allowed by preview CORS; PR #100 now includes both configured Vercel origins. The requested production domain has not been transferred or promoted to the organisation-linked project; that requires explicit owner approval.
- Current Supabase Edge Function inventory: **72 functions, all 72 reported ACTIVE**. ACTIVE is deployment state only, not end-to-end health.
- Branch protection and required-reviewer configuration remain NOT VERIFIED because the available GitHub connector does not expose the required ruleset/branch-protection read.

### Live Supabase data and opportunity coverage

| Measure | Current read-only result |
|---|---:|
| `sector_opportunities` | 62,295 |
| Source-verified opportunity records | 5,189 |
| Verified-open opportunity status | 932 |
| Verified-not-open opportunity status | 79 |
| `sector_source_registry` entries | 91 |
| Enabled source entries | 12 |
| Healthy source entries | 38 |
| Open-data rights entries | 19 |
| Country-sector coverage rows | 4,233 |
| Countries represented in coverage catalogue | 249 |
| Country-sector rows assessed | 0 (all 4,233 are `not_assessed`) |

Registry health, enabled state, rights status, recent source runs and verified opportunity status are separate dimensions. A country catalogue entry is not evidence of active source coverage. The source-run inventory shows only a subset of named feeds with successful recent runs; no global coverage claim is justified.

### Application execution and receipt integrity

- `job_applications`: 3,272 records; 2 have `submission_route_verified=true`; 0 have `adapter_verified=true`.
- `velora_portal_submission_attempts`: 1 attempt is in `unknown` status. It is not a confirmed submission and must be reconciled against the destination before any retry.
- `application_preparation_jobs`: 2,107 queued jobs have `available_at` in 2099; 252 are ready. The scheduled application preparer is disabled.
- The single application profile has browser automation and run-when-online enabled, but `auto_submit_enabled=false` and `require_approval_for_portal=true`; automatic submission is therefore not enabled by profile policy.
- Production `velora-automation-approval` v10 still writes the approval decision and audit event separately; deployed `velora-browser-agent-queue` v10 lacks the approval-stamp claim gate from PR #91. The three PR #91 migrations (`20261225160000`, `20261225170000`, `20261226030000`) are absent from production migration history. PR #91's atomic approval/audit and owner-stamp fixes passed exact-head CI, but remain draft and not deployed.
- All 4,112 rows in `automation_jobs` currently belong to `source_opportunity_triage`; there are no existing application-submission task-family rows in that table. No application was submitted during this audit.

### Outbound email

- Production communication policies keep email, automatic sending and auto-negotiation disabled; external-message approval is required and the automatic daily cap is zero. The sender cron is disabled.
- Deployed `velora-email-auto-sender` v22 has no suppression-table or live-prospect lookup in its deployed source. Its current pause check only pauses when the secret equals `true`; an unset or malformed value does not fail closed.
- Deployed `velora-action-dispatcher` v7 uses wildcard CORS and has no suppression lookup in its deployed source.
- Deployed `velora-email-reply-monitor` v6 does not contain the pending-notification revisit/reconciliation logic now present in repository code.
- Production lacks `velora_email_suppressions` and `velora_email_delivery_review`; the associated production suppression schema/RPC is not deployed.
- PR #85 is the authoritative route-test candidate. Exact-head run `51913233232` passed all five jobs on `f60cf748b0a73338d5c86b88bbe646872cf4fa25`. The actual HTTP-handler suite passed 19/19 tests for both routes, including suppression, failed lookup, missing/unverified/unapproved/do-not-contact prospects, claimed actions, concurrency, valid mock-provider invocation and unknown CORS origins. The broader outbound helper suite passed 88 tests and the review-handler suite passed 10 tests. Tests used mocks and a sanitized environment; no Gmail call or real email was made.
- PR #97 was closed as a duplicate of #85 because its pause helper and regression test were byte-for-byte identical. Keep email disabled until migration, reviewed code, production function deployment and live no-send verification are complete.

### Source rights and CanadaBuys

- Deployed `velora-scheduled-worldbank-discovery` v17 is byte-for-byte identical to the registry-gated implementation in PR #90. The exact production World Bank registry row is disabled/degraded, so the function should skip before publisher access.
- The deployed `velora-scheduled-remote-work-discovery` v24 checks exact Jobicy and Himalayas registry entries for enabled/open-data/healthy status and does not fetch Remote OK. However, current `main` source is stale: it fetches Remote OK, Jobicy, Arbeitnow, Himalayas and We Work Remotely before any registry permission check, then upserts a combined source row. A future deployment from `main` could reintroduce unapproved publisher requests. PR #90 now restores the exact deployed v24 implementation into its feature branch, adds a Deno type-check and a source-contract regression; exact-head run `51914955414` passed all five jobs on `8dfa4676d902fa9d5225dfeed860ca5145df6258`. Production is currently gated; repository-source drift remains until #90 is independently reviewed and merged.
- A remaining production tenant-isolation defect exists in `freelance-discovery` v19: when no `VELORA INTELLIGENCE` workspace membership is found, it falls back to `memberships[0]`. PR #90 changes this to fail closed. Its exact-head run `51910183518` passed all five jobs on `a1f3831137c5cf47c46ca92632aba3ecb65d1c95`. PR #99 was closed as a duplicate because its World Bank implementation is already included in #90.
- CanadaBuys CSV import schedule is active but its latest recorded run (25 Dec 14:00 UTC) failed with `job startup timeout`; official reconciliation schedule is disabled and its latest recorded run also failed with startup timeout. CanadaBuys triage refresh last succeeded on 26 Dec 07:10 UTC.
- PR #96 exact-head run `51909174293` passed all six jobs on `43471b8ce5a80095fba16934b48746d100bf9969`. It covers null/malformed/expired dates and explicit open/closed states. Important limitation: its PostgreSQL 17 test builds a minimal hand-written `sector_opportunities` fixture; it is not a production-equivalent schema/policy clone and does not satisfy the staging migration gate.

### Revenue, payments and commerce

| Measure | Current read-only result |
|---|---:|
| `global_revenue_pipeline` | 25,829 |
| `global_sales_prospects` | 17 |
| `commercial_proposals` | 0 |
| `commercial_contracts` | 0 |
| `global_revenue_channels` | 12 |
| `store_products` | 6 |
| `store_orders` | 10 (all pending) |
| `global_revenue_ledger` | 0 |

- Deployed `paystack-webhook` v18 still hardcodes the historical workspace UUID when writing receipts. Deployed `store-admin-ops` v12 does not include the canonical Vercel production origin in its CORS allowlist.
- PR #98 fixes dynamic workspace resolution, provider-confirmed receipt validation, idempotency, exact Vercel CORS and the read-only revenue snapshot. Exact-head run `51911743879` passed all six jobs on `d0c0bc65d0f408d1f8982cb8b36f7977f42a7d83`. Production migration `20261226170000` is not applied. No ledger-backed revenue exists; pending order value is not revenue.
- PR #60 (Shopify OAuth callback/Vault finalisation) is merged and its exact-head CI passed. However production migration `20261224180000_shopify_oauth_finalize` is absent, the `commerce-connection-callback` Edge Function is not deployed, and there are zero Shopify connection records. Shopify is implemented in repository code and CI-tested, not production-deployed or live-verified.
- One Gmail connection is recorded as connected. No Shopify connection is recorded.
- PR #100 restores the deployed generic `velora-platform-connection` v2 source into Git, allows the configured organisation Pages and both configured Vercel origins, and corrects the default OAuth return path from the nonexistent legacy `account-centre.html` to the existing `platform-connections.html` on organisation Pages. `VELORA_ACCOUNT_CENTRE_URL` remains an override; its secret value was not read. Latest exact-head run `51915505593` passed all five jobs on `0857c0abd5c66fed3ceff5f8c4e71670f7e43a81`. No OAuth connection or token operation occurred.

### Cron reliability and performance

- 24 cron schedules are active and 3 are disabled.
- In the last 7 days, 21,908 cron runs were recorded: 21,283 succeeded and 625 failed (2.85% failures).
- All 625 failures clustered on 25 Dec between 11:30 and 16:59 UTC: 614 startup timeouts and 11 statement timeouts. Statement timeouts were 4 each for opportunity-task-generator and revenue-pipeline-sync, and 3 for CanadaBuys triage. The three jobs subsequently recorded successes on 26 Dec, including opportunity-task-generator and revenue-pipeline-sync at 07:15 UTC.
- Successful cron execution durations over the same 7-day window (not end-user latency): opportunity-task-generator p50 5.19s / p95 50.16s / max 104.71s (649 successes); revenue-pipeline-sync p50 4.50s / p95 24.06s / max 63.68s (615); global-work application queue p50 3.41s / p95 9.08s / max 152.50s (1,859); CanadaBuys triage p50 3.52s / p95 4.29s / max 16.60s (214); UK procurement process p50 0.07s / p95 0.51s / max 19.52s (3,138).
- These are cron invocation durations only; no benchmark of opportunity records/second, application submissions/day, external API latency or resource saturation has been completed.
- The email auto-sender, application preparer and CanadaBuys official reconciliation schedules are disabled. No one-million-search-per-second or 20,000-application-per-day capacity claim is supported by a benchmark.

### Security, backups and release controls

- Supabase security advisor reports 10 SECURITY DEFINER functions executable by authenticated users and 15 RLS-enabled tables without policies. Catalog ACL checks on the inspected no-policy tables show no anon/authenticated grants, consistent with service-role-only use; this is not a blanket finding of exploitable exposure. Review each function/caller individually.
- Leaked-password protection is disabled and remains a security configuration item.
- The repository has no `package.json`, `deno.json` or `deno.lock`; it uses static scripts and Deno URL imports. `npm audit` is therefore not applicable, and a full Deno dependency advisory/lockfile scan was not available through the connected GitHub tools. Dependency vulnerability status is NOT VERIFIED.
- No production-equivalent staging database is available. The only second Supabase project (`rygyzynieemdsuwfaaim`) is ACTIVE_HEALTHY but its public schema has zero tables; it is not a production clone. No production backup/restore rehearsal, rollback rehearsal or end-to-end Vercel preview accessible outside SSO is evidenced.
- No branch-protection/ruleset verification or independent security review of the current release PRs is evidenced.

### Current PR disposition

| PR | Current disposition | Exact-head evidence / remaining gate |
|---|---|---|
| #56 | Closed, unmerged; superseded by #90 | Older source-rights branch; CI passed on its historical head. |
| #57 | Closed, unmerged; superseded by #85 | Earlier email-safety branch; historical CI passed. |
| #58 | Closed, unmerged | Historical CI failed; do not revive duplicate implementation. |
| #59 | Closed, unmerged | No exact-head run observed; suppression/reconciliation code is in main, but production schema/functions are absent. |
| #60 | Merged | CI passed; production callback/migration still absent. |
| #61 | Closed, unmerged; superseded by #88 | Historical preparation CI passed; #88 is the current hardened candidate. |
| #62 | Closed, unmerged; dependent on #59 branch | Historical migration-test alignment CI passed; #85's current workflow exercises the migration fixture. |
| #63 | Closed, unmerged; superseded by #96 | #96 is cleanly based on main; its test fixture is not a production clone. |
| #82 | Open | Pages hostname fix; Actions `action_required`, no jobs. |
| #85 | Open draft | All five exact-head CI jobs pass; independent review and staging outstanding. |
| #87 | Open draft | Five jobs passed on `ffa83cac70d562357600a8200ba3a3957e0afbd2`; mocked Grants.gov tests only. |
| #88 | Open draft | Five jobs passed on `4214a8d0cffbdf0ea4f56c17e88d1dea8399297e`; mocked provider/persistence only; preparer cron remains disabled. |
| #90 | Open draft | Five jobs passed; fail-closed freelance workspace membership fix remains unreviewed. |
| #91 | Open draft | Atomic approval/audit and claim-stamp tests pass; production migrations/functions remain old. |
| #96 | Open draft | Six jobs passed; minimal fixture only, not production-equivalent staging. |
| #98 | Open draft | Six jobs passed; provider receipt and revenue dashboard code not deployed. |
| #100 | Open draft | Five jobs passed; generic platform connection source restoration only. |
| #101 | Open draft | Five jobs passed after fixing one relative link; directory only, no browser-render verification. |
| #97 | Closed duplicate of #85 | Identical pause helper and test. |
| #99 | Closed duplicate of #90 | Identical World Bank implementation and type-check coverage. |

All current release PRs remain unmerged. Their exact-head CI is useful evidence but does not replace independent review or production-equivalent staging. Branches based on the prior main SHA are one commit behind current main; confirm base alignment before any merge decision.

### Release decision and next blockers

1. Keep email and application auto-submission disabled. Do not enable live workflows while deployed Edge Functions and database migrations lag the reviewed code.
2. Complete independent security review for #85, #90, #91, #96 and #98; include #100 and #101 in their relevant review scopes.
3. Obtain a realistic isolated staging copy of production schema, RLS, grants, Auth, Vault and relevant data. Rehearse every migration there; the current disposable PostgreSQL fixtures are not substitutes.
4. Align the Vercel project to the correct organisation repository and produce a preview from current main; test it functionally before any production promotion.
5. Resolve the CanadaBuys importer startup failure and validate the official reconciliation path in staging.
6. Reconcile the one unknown application attempt against the destination before retrying.
7. Verify backup/restore, rollback, monitoring and branch-protection requirements.
8. Obtain explicit owner approval before any production migration, Supabase function deployment, Vercel production promotion, schedule/policy activation or external action.


## Executive summary

- **Overall completion:** 11% of the 18 release acceptance criteria are fully evidenced (2 passed, 7 partially evidenced, 9 blocked/not met). This is a strict release-readiness measure, not a measure of how much code exists.
- **Current operational status:** Main remains `977bf603ca23a3db6f5da5ac448f79ef05c1596d`. Supabase is ACTIVE_HEALTHY, but production RPCs still lack approval-stamp and independent-receipt guards. The public Vercel URL is attached to a project linked to the personal repository, not this organisation repository. Production readiness remains blocked.
- **Production readiness decision:** **NOT PRODUCTION READY**.
- **Critical remaining risks:** production application claims do not require owner approval stamps; submission-report RPCs accept caller-reported receipts without provider evidence; email suppression/review tables and Shopify OAuth callback/finalisation are absent from production; no realistic staging clone or restore evidence; Vercel domain/repository mismatch and build-rate limit; no independent security review; branch protection remains unverified.


## Current audit refresh — 26 December 2026, 07:23 WAT

This section supersedes the older baseline and PR snapshots later in this document. Historical notes are retained for traceability; use this refresh as the authoritative current state.

### Current decision

- **Production readiness: NOT READY.**
- **Acceptance criteria: 2 passed, 7 partially evidenced, 9 blocked/not met (11% fully evidenced).**
- **No merge, production migration, production deployment, real email, application submission, merchant authorisation, purchase, payment or legal/financial action was performed during this audit.**
- Main exact SHA remains `977bf603ca23a3db6f5da5ac448f79ef05c1596d`.
- GitHub branch-protection settings and required-reviewer rules are **NOT VERIFIED**; available GitHub access did not provide evidence for those settings.
- No production backup/restore rehearsal or production-equivalent Supabase staging clone is evidenced. A Supabase development branch was not created because branch compute may incur cost and no paid staging cost was approved.

### Current production data

| Area | Live result | Interpretation |
|---|---:|---|
| Source registry | 91 records | Registry size is not active coverage |
| Enabled sources | 12 | Only a subset is enabled |
| Healthy sources | 38 | Health alone does not imply permission |
| Open-data approved sources | 19 | Rights status alone does not imply ingestion |
| Enabled + healthy + open-data | 11 | Only these satisfy all three current gates |
| Sources with success in last 7 days | 19 | Includes sources not necessarily enabled now |
| Sector opportunities | 62,295 | Most remain unverified |
| Verified-open opportunities | 932 | Includes all records whose current-status verification is verified_open |
| Verified-not-open opportunities | 79 | Not active opportunities |
| Generic verified status | 1 | Not equivalent to verified-open |
| Unverified opportunities | 61,283 | Must not be advertised as verified |
| Country-sector coverage | 4,233 rows across 249 countries | Every row is `not_assessed`; global coverage is not verified |
| Job applications | 3,272 | 2,997 queued; 275 ready for review |
| Applications with verified route | 2 | Only two route flags are true |
| Applications with verified adapter | 0 | No adapter is production-verified |
| Preparation jobs | 2,359 | 2,107 queued jobs are deferred more than one year; 252 are ready |
| Application profiles | 1 | Automation and run-when-online are true; auto-submit is false; portal approval is required |
| Browser workers | 1 online | Worker is not paused, but there are no application-submission automation jobs at present |
| Store orders | 10 | All 10 are pending; 0 paid |
| Revenue ledger | 0 rows | No provider-confirmed revenue is recorded |
| Revenue pipeline | 25,629 rows | Pipeline entries are not sales or collected cash |
| Sales prospects | 17 | Verification/contact approval remains separate |
| Service proposals | 21 | Proposals are not signed contracts |
| Revenue channels | 12 | Permission/connection status must be checked per channel |
| Clients / deals / contracts / commercial proposals | 0 each | No verified customer contract base is recorded |

Opportunity status totals: 61,283 unverified, 932 verified-open, 79 verified-not-open and 1 generic verified. The 249-country catalog and 4,233 country-sector rows are catalog/coverage records only; all coverage assessments remain not_assessed.

### Application execution and receipt integrity

- Production `velora_claim_browser_application_tasks` is a SECURITY DEFINER RPC executable by authenticated users. Its current production definition creates queued application tasks with `requires_human_approval=false` and does not require `approved_by`/`approved_at` stamps before claiming. The current user profile has auto-submit disabled and portal approval required; there are no application-submission automation jobs and zero currently claimable application rows. One submission case is at a human checkpoint. Nevertheless, the database claim path is not release-safe if eligible rows appear.
- Production `velora_report_browser_application_task` and `velora_report_submission_task` both accept the `receipt_detected` outcome without independent provider evidence. This is a receipt-integrity defect: caller-reported URLs/references must not become independently verified submission receipts.
- PR #91 adds owner/admin approval, atomic approval-plus-audit RPC handling and approval-stamp claim requirements. PR #98 adds server-side provider-evidence requirements and blocks caller-attested receipt promotion. Both are draft and unapplied to production.
- No adapter is verified, and the browser extension tests explicitly prevent clicking submit buttons or accepting legal declarations. Preparation, filling and handoff must never be counted as a submitted application.
- Production `automation_jobs` currently contains source-opportunity-triage tasks only; no `application_submission` task family rows were returned. The active global-work queue cron does not establish that any application was submitted.

### Outbound email

- All three live communication-policy rows remain disabled for email, auto-send and auto-negotiation; approval is required and the daily auto-send cap is zero.
- The email auto-sender cron is inactive. The reply-monitor cron is active.
- Production tables `velora_email_suppressions` and `velora_email_delivery_review` are absent from the queried public schema, and the associated suppression RPC is not present in the production routine inventory.
- Main contains suppression/reconciliation helper code and pending-notification lifecycle tests, but production schema support is missing.
- PR #85 passes shared-helper tests, not the required actual HTTP-handler route tests for both `velora-email-auto-sender` and `velora-action-dispatcher`. Route-level proof remains blocked.
- PR #97 adds a fail-closed server pause: only the exact explicit release value allows the sender to proceed. Its CI passes; it is not deployed.
- No live email was sent during this audit.

### Production Edge Function inventory

The following relevant production Edge Functions are ACTIVE at the listed deployed versions: `paystack-webhook` v18, `store-admin-ops` v12, `velora-email-auto-sender` v22, `velora-action-dispatcher` v7, `velora-email-reply-monitor` v6, `velora-scheduled-application-preparer` v16, `velora-browser-agent-queue` v10, `velora-scheduled-worldbank-discovery` v17, `commerce-connection-start` v7 and `velora-shopify-sync` v3. `commerce-connection-callback` is absent from the deployed function inventory. ACTIVE means deployed status only; it is not proof of a healthy end-to-end route.

Cron inventory: 24 active, 3 inactive (27 total). The global-work application queue and preparation requeue schedules are active; the email auto-sender and application preparer schedules are inactive; the email reply monitor is active; the CanadaBuys official reconciler is inactive. Recent pg_cron run status alone is not sufficient to prove successful downstream function execution.

### Shopify and commerce

- The private commerce foundation tables exist, but production has 0 Shopify provider connections and 0 Shopify OAuth state rows.
- The Shopify finalisation migration `20261224180000` is absent from production migration history; `commerce-connection-callback` is not deployed. `commerce-connection-start` is active, but a start function alone is not a complete OAuth lifecycle.
- The existing `velora-shopify-sync` function is active at version 3; no connected merchant or sync was verified.
- PR #60 is merged into GitHub main, but its approvals came from a user-associated alternate account rather than an independent security reviewer. Its OAuth migration/callback is not production-deployed; refresh, uninstall/revocation and merchant-isolation behavior are not live-verified.
- Paystack production currently has 10 pending orders, 0 paid orders and 0 ledger receipts. Merchant approval reported by the user is not proof of end-to-end payment verification.
- PR #98 combines live-only Paystack webhook/owner reconciliation, provider-confirmed receipt enforcement and the read-only Revenue Operations snapshot. Its exact-head GitHub CI passed, but no Vercel preview was created because the Vercel Hobby build-rate limit was reached.

### Source rights and CanadaBuys

- The exact World Bank Procurement Notice source row is `enabled=false`, `rights_status=open_data`, `health_status=degraded`. The scheduled importer must therefore make no publisher request. Production Edge Function `velora-scheduled-worldbank-discovery` is active at version 17; main-branch source alignment is being restored in PR #99.
- PR #90 adds registry-rights preflight for scheduled source ingestion and passes exact-head CI.
- PR #87 adds bounded read-only Grants.gov status verification and passes CI; it is not a production deployment or proof of all Grants.gov opportunities being accessible.
- PR #96 preserves existing CanadaBuys deadlines when incoming dates/status are missing or malformed and keeps ambiguous records unverified. Its PostgreSQL 17 disposable migration test and full source CI passed. The test is not a production clone or production migration.
- Source registration, successful API access, active ingestion and verified opportunities are distinct states. Do not claim country coverage from catalog presence.

### Security findings

- Supabase security advisors report 10 SECURITY DEFINER functions executable by authenticated. Read-only inspection found that most of the reviewed functions do check `auth.uid()` and membership or constrain updates to the caller's own rows; do not blanket-revoke them without mapping callers.
- The production application claim RPCs do not require owner approval stamps; the submission report RPCs accept `receipt_detected` without provider evidence. These are the concrete release-critical database defects addressed by PRs #91 and #98.
- Leaked-password protection is reported disabled by the Supabase security advisor. This must be reviewed and enabled through an approved security change.
- Fifteen RLS-enabled tables have no policies in the advisor output. Several are private/service-only; review exposure and intended access table-by-table rather than adding broad policies.
- The reviewed `SECURITY DEFINER` functions use pinned empty search paths. `record_sector_source_run` checks workspace membership; submission-case sync RPCs filter by the authenticated user's own records.
- No credential values were read or exposed. No secret values were printed or committed.
- Dependency advisory coverage, full XSS/CSRF/SSRF testing, production tenant-isolation tests and branch-protection rules are not fully verified.

### Vercel and hosting

- Two Vercel projects exist. The legacy project `velora-intelligence-site` is linked to `odorhenry002/velora-intelligence-site`; the user-facing domain `velora-intelligence-site.vercel.app` is attached to that project and therefore does not establish deployment of the organisation repository.
- The organisation project `velora-intelligence-site-org` is linked to `velora-intelligence-org/velora-intelligence-site`. Its production-labelled deployment is from branch `security/provider-confirmed-revenue-only` at an older feature-branch SHA, with the project alias `velora-intelligence-site-org.vercel.app`.
- The organisation project's current-main preview build at SHA `977bf603ca23a3db6f5da5ac448f79ef05c1596d` completed. PR #96 preview build also completed, but SSO protection prevents anonymous functional testing of non-custom domains.
- PR #98's exact-head Vercel build was blocked by the Hobby build-rate limit; no paid upgrade was requested or purchased.
- The requested production domain has not been moved between projects. Reassigning it would affect live routing and requires explicit owner approval after release gates pass.
- No production promotion or deployment was performed.

### Exact-head pull request inventory

| PR | Head SHA | Purpose / current result | CI / review | Disposition |
|---|---|---|---|---|
| #99 | `36ef9d6129d0e48a08643aa809bafc10447c9374` | World Bank source-rights gate | Exact-head CI passed; no independent review | Draft; keep |
| #98 | `9a6a7055de660e19a8f962702b41e2d7316246f2` | Paystack receipt integrity + revenue operations integration | Exact-head CI passed; Vercel preview blocked by build-rate limit; no independent review | Draft; keep |
| #97 | `6f5ca7655232c4a3bd375f65c32396ee3acb56df` | Fail-closed email pause default | Exact-head CI passed; no independent review | Draft; keep |
| #96 | `43471b8ce5a80095fba16934b48746d100bf9969` | CanadaBuys deadline/status preservation | Exact-head CI passed; preview build ready but SSO blocks functional test; no independent review | Draft; keep |
| #91 | `d961ef4d083f91ee240cb9304df4090202220d42` | Owner approval + atomic audit + task claim gates | Exact-head CI and migration tests passed; no independent review | Draft; keep |
| #90 | `a1f3831137c5cf47c46ca92632aba3ecb65d1c95` | Source rights before scheduled ingestion | Exact-head CI passed; no independent review | Draft; keep |
| #88 | `4214a8d0cffbdf0ea4f56c17e88d1dea8399297e` | Truthful preparation/provider hardening | Exact-head CI passed; no independent review | Draft; keep |
| #87 | `ffa83cac70d562357600a8200ba3a3957e0afbd2` | Bounded read-only Grants.gov verification | Exact-head CI passed; no independent review | Draft; keep |
| #85 | `2f61d5427a10f89ec2a0b03455323407ed0537ee` | Outbound email no-send regression helpers | CI passed; actual route-level HTTP tests still missing; no independent review | Draft; keep as incomplete |
| #82 | `de7fbf503e928fcb798e774c2a1bc12af1b3d920` | Organisation GitHub Pages health-check hostname | GitHub Actions `action_required`; no jobs ran | Open; owner must approve workflow run |
| #78 | `038e086de3825289b076164d854bb38415fa584e` | Readiness report | Exact-head CI passed | Open; update with this refresh |
| #64 | `af92b5c973fec14f5e8dcd6934a6d3d5cd094450` | Evidence-based current-status verifier design | Documentation draft; not an implementation | Keep as design reference |
| #16 | `3cdf7d087b25586b4610e6001d22b28f07460f88` | Revenue operations build-plan documentation | Non-mergeable; no current implementation evidence | Historical/design reference |
| #7 | `1df78b2861c3dbe85fcea07df7dbe343b4daf110` | Windows Playwright desktop agent | Non-mergeable; not deployed or operationally verified | Hold; assess against existing browser extension |

Closed as superseded to reduce duplicate branches: #15, #56, #61, #65, #66, #67, #71, #72, #73, #75, #76, #81, #83, #93, #94 and #95. PR #92 was consolidated into #98. PR #57/#58/#59/#62/#63 remain historical closed work; PR #60 is merged but not production-deployed. No pull request was merged by this audit.

### CI evidence and limitations

- #98 exact-head run `51910774688`: provider-revenue migration, general PostgreSQL migration, source validation and Shopify migration/Vault/OAuth checks all passed.
- #96 exact-head run `51909174293`: CanadaBuys PostgreSQL 17 migration test, source validation, general migration and Shopify jobs passed.
- #91 exact-head runs `51910361946` and `51910361941`: extension/queue, source, PostgreSQL migration and Shopify jobs passed.
- #90 run `51910183518`, #97 run `51909804240`, and #99 run `51910564048`: exact-head CI passed.
- #87 and #88 CI passed; #85 shared-helper tests passed but do not constitute actual HTTP-route proof.
- #82 run `51867125678` returned `action_required`; no jobs ran.
- Disposable PostgreSQL tests are useful regression evidence but are not a production-equivalent Supabase clone with real RLS, Vault, grants, extensions, policies and data shape. No production migration has been applied.

### Acceptance criteria status

| # | Criterion | Status |
|---:|---|---|
| 1 | Existing app builds successfully | PASS — main and PR #96 static preview builds completed |
| 2 | Required CI passes on exact release commit | BLOCKED — no approved release commit exists |
| 3 | Critical/high security issues resolved | BLOCKED — approval and receipt RPC defects remain in production |
| 4 | Migrations tested against realistic isolated production clone | BLOCKED — only disposable PostgreSQL fixtures; no Supabase staging clone |
| 5 | Authentication, authorisation and tenant isolation | PARTIAL — multiple owner/member tests pass; production RPC gaps remain |
| 6 | Suppression enforced at every actual email route | BLOCKED — production suppression/review tables absent; route tests incomplete |
| 7 | Actual route-level no-send regression tests | BLOCKED — current tests exercise shared helpers, not both HTTP handlers |
| 8 | Duplicate/concurrent sending prevented | PARTIAL — shared helper tests cover atomic claims/concurrency; route-level proof missing |
| 9 | Email reconciliation preserves human review/dismissal | PARTIAL — main code and unit tests cover it; production review schema absent |
| 10 | Shopify OAuth isolated security/integration | PARTIAL — isolated CI passes; production callback/migration and full refresh/uninstall lifecycle absent |
| 11 | CanadaBuys ambiguous status/deadline preservation | PARTIAL — PostgreSQL 17 regression tests pass; no staging or production application |
| 12 | Opportunity records have traceable evidence | PARTIAL — evidence fields exist, but 61,283 records are unverified and source coverage remains unassessed |
| 13 | Application states distinguish prepared/submitted/verified receipt | BLOCKED — production report RPCs accept caller-attested `receipt_detected` |
| 14 | Payment reporting counts only provider-confirmed payments | BLOCKED — no live receipts; PR #98 not deployed |
| 15 | Vercel preview passes functional tests | BLOCKED — SSO prevents functional test; PR #98 build-rate limited |
| 16 | Production deployment has tested rollback | BLOCKED — no rollback rehearsal |
| 17 | Monitoring, logging and recovery operational | PARTIAL — cron and HTTP response history exists; backup/restore and alerting are unverified |
| 18 | No unauthorised live actions during testing | PASS — no external email, application, merchant authorisation, purchase or payment initiated |

### Prioritised blockers

**Critical**
1. Apply neither approval nor receipt migrations to production until realistic staging, rollback and independent review are available; meanwhile keep application execution gated.
2. Replace production claim/report RPC behavior with approval-stamped claims and independently verified receipt promotion. Current production definitions do not enforce those controls.
3. Do not enable email automation: production suppression/review schema is absent and actual route-level no-send tests remain incomplete.
4. Keep automatic application submission disabled; there are zero verified adapters and only two verified routes.

**High**
1. Resolve Vercel project/domain mismatch. Obtain explicit owner approval before moving `velora-intelligence-site.vercel.app` to the organisation-linked project.
2. Obtain an accessible preview path or resolve the Vercel build-rate limit without paid upgrades; functional testing remains mandatory.
3. Complete independent security review and verify GitHub branch protection/required checks.
4. Complete Shopify callback/finalisation deployment and lifecycle verification only in isolated staging; no real merchant authorisation.
5. Reconcile the 2,107 deferred preparation jobs and restore the intended worker schedule only after safe claim/approval logic is deployed.

**Medium**
1. Complete the source registry and country-sector assessment, and only enable sources with explicit rights and health evidence.
2. Review SECURITY DEFINER grants and RLS findings function-by-function; do not blanket-revoke or broadly open policies.
3. Establish backup/restore and migration rollback evidence using an approved staging environment.
4. Measure throughput, latency and resource limits before setting daily search or application targets.

### Required approvals before release

- Independent security/code review for each release PR.
- Owner approval to move the production Vercel domain from the legacy personal-repository project to the organisation-linked project.
- Approval for any staging resource that may incur cost.
- Explicit approval for production migrations and deployment after staging/rollback gates pass.
- Separate approval for live merchant authorisation, real email sending, application submission and any legal/financial commitment.


## Historical baseline (superseded by current audit refresh)

- Repository: `velora-intelligence-org/velora-intelligence-site`
- Default branch: `main`
- Main exact SHA: `977bf603ca23a3db6f5da5ac448f79ef05c1596d`
- Production URL: `https://velora-intelligence-site.vercel.app`
- Production Vercel deployment: **READY** with alias assigned; deployed SHA 07430895c06faffd076fbdf27052d57cd75de446 is 133 commits behind main. External anonymous access remains NOT VERIFIED; the Vercel SSO policy may gate the default alias.
- GitHub repository visibility: public
- GitHub caller permission: admin
- Main source-validation run: success at SHA `977bf603ca23a3db6f5da5ac448f79ef05c1596d` (run `51853263233`).
- Latest scheduled health check: failure at SHA `977bf603ca23a3db6f5da5ac448f79ef05c1596d` (run `51860456658`).
- Branch protection: **NOT VERIFIED**; GitHub API returned 403 to the current token.
- No live email, application, merchant authorisation, purchase, payment, or legal action was initiated.

## Historical PR snapshot (superseded by current PR inventory above)

| PR | Current state | Exact head SHA | Base/head | CI | Security/merge assessment | Disposition |
|---|---|---|---|---|---|---|
| 57 | Open draft | `c999c07c8c55405f5a05139fd79a9dba2aa69d80` | `main` / `audit/outbound-email-safety-controls` | Source validation success; mergeable conflict | Documentation-only predecessor; duplicate implementation | Do not merge duplicate; retain only as historical evidence |
| 58 | Open draft | `18bdb94d065d1dd9742e1dd130faa1863b27b55d` | `main` / `feature/outbound-email-enforcement` | Source validation failure; mergeable conflict | Overlapping implementation | Reconcile, do not merge duplicate |
| 59 | Open draft | `dde09f05c8e0d9cfe9dfb87320ea03a26f598e9e` | `main` / `audit/outbound-email-safety-implementation` | Migration and source checks success; mergeable conflict | Strongest outbound implementation, but missing independent route review until follow-ups | Preserve and reconcile on current main |
| 60 | Merged | `90fc4af9fc40bbb4d04e128991da1cdc088ecf5d` | `main` / `milestone-4/shopify-oauth-callback` | Shopify vault, migration and E2E checks success | Approved by six live review submissions | No production merchant authorisation initiated |
| 61 | Open draft | `0c53f8339e19e37cda711cbd12b464143e86dfbe` | `main` / `milestone-5/preparation-provider-hardening` | Source validation success; conflicting | Truthful preparation implementation needs fresh main reconciliation and independent review | Hold; not mergeable without conflict resolution |
| 62 | Closed | `3477de270030f49a29189ef606bd414ec0f68f3c` | `audit/outbound-email-safety-implementation` / `fix/outbound-suppression-test-schema-alignment` | Migration and source checks success | Test alignment follow-up | Evidence only; merged or incorporated follow-up status must be rechecked before release |
| 63 | Closed | `1db290424541a8cd7e7329a49b73c1cacaab2ce8` | `audit/outbound-email-safety-implementation` / `fix/canadabuys-tristate-status-verification` | Migration and source checks success | Deadline/status fix; approved but closed | Replayed separately in PR 73 and fix branch |
| 71 | Open draft | `95f8f8b9372406f8ca477a421062049d22cc07ad` | `main` / `reconcile/outbound-safety-from-main` | Success | Main reconciliation branch | Review as candidate authoritative outbound implementation |
| 73 | Open draft | `ef5854434370881f8ca19197c0cf808a0eb71502` | `main` / `replay/canadabuys-tristate-on-main` | Migration and source checks success | Replays CanadaBuys fix on main | Add isolated parser follow-up; do not merge until independent review |
| 77 | Open draft | `33b18679c5fb25d1f734a1872205604f3acd307e` | `main` / `security/action-request-owner-approval-rpc` | One migration test failure | Owner-approval migration; isolated failure was a test-harness privilege omission | Follow-up fix branch `fix/action-request-owner-approval-test` at `480034e` passes locally |
| 79 | Open | `11e8024d62b51edf0c3b588ee60e078af26e796a` | `replay/canadabuys-tristate-on-main` / `fix/canadabuys-deadline-parser` | No workflow checks; feature-branch PR base | Date-only deadline parser fix | Mergeable; run exact CI through the replay branch before release |
| 80 | Open | `480034e4e5312f50a5d53a28c9bf31a245b6d520` | `security/action-request-owner-approval-rpc` / `fix/action-request-owner-approval-test` | No workflow checks; feature-branch PR base | Test-harness privilege grant fix | Mergeable; rerun exact PR workflow from the security branch before release |
| 81 | Open | `6c8b32c1e1aeef483fe225270926f526ddcb8ebc` | `reconcile/outbound-safety-from-main` / `fix/outbound-email-pause-mjs` | No workflow checks; feature-branch PR base | `.mjs` pause-helper syntax fix | Mergeable; Node syntax and pause tests pass locally |

## Changes completed

- Added a dedicated fix branch for PR 77’s SQL test harness: `fix/action-request-owner-approval-test`, exact SHA `480034e`, pushed, not merged.
- Added a dedicated CanadaBuys parser fix: `fix/canadabuys-deadline-parser`, exact SHA `11e8024`, pushed, not merged.
- Added a dedicated outbound pause-helper syntax fix: `fix/outbound-email-pause-mjs`, exact SHA `6c8b32c`, pushed, not merged.
- PR #71’s latest source-validation failure was traced to TypeScript-only annotations in `_shared/email-automation-pause.mjs`; the `.mjs` helper now has JavaScript syntax and its 3 Node tests pass.
- The CanadaBuys parser now accepts valid `YYYY-MM-DD` deadlines, while null, malformed and unknown evidence remain unverified.
- No repository PR was merged and no production migration or deployment was performed.

## Verification evidence

### Static and application validation

- Static validator passed: 340 source/document files and 133 HTML pages checked.
- No duplicate HTML IDs, broken local links, inline JavaScript syntax errors or obvious secret literals were found.
- 59 Node tests passed.
- 88 outbound Deno tests passed.
- 12 route no-send/reconciliation Node tests passed.
- Full Deno suite was partially blocked by JSR package resolution in this environment; no test failure was observed in the independently runnable outbound suites.

### Database

- Fresh PostgreSQL 17 isolated outbound migration test: **PASS**.
- Fresh PostgreSQL 17 concurrent outbound claim test: **PASS**, with exactly one manual and one automatic claimant winner per scenario.
- CanadaBuys isolated migration test: **PASS** for null, malformed, expired, explicitly open, explicitly closed and whitespace/normalization cases.
- CanadaBuys parser edge eval on the fix branch: **PASS**.
- PR 77 owner-approval migration harness: **PASS** locally after adding `organization_members` SELECT privilege to the isolated test fixture.
- Production Supabase deployed schema, migrations, RLS, Edge Functions and cron execution: **NOT VERIFIED**.

### Security and outbound email

- Route-level tests cover both `velora-email-auto-sender` and `velora-action-dispatcher` for suppression, lookup failure, missing/unverified/unapproved prospects, DNC, already-claimed actions and concurrent workers.
- Tests prove mocked-provider invocation only for a valid approved test action.
- Human-review and reviewed/dismissed reconciliation preservation tests passed.
- Production provider credentials, real recipient records and live sending were not used.

### Shopify OAuth

- Existing Shopify branch implementation and CI checks passed migration, Vault, callback and E2E validation at `90fc4af9`.
- Independent live merchant authorisation and API catalogue synchronisation were not initiated.

## Blocker register

| Severity | Blocker | Root cause | Required fix | Owner | Dependency | Verification method | Approval required |
|---|---|---|---|---|---|---|---|
| Critical | Production DNS hostname unresolved | Vercel DNS/domain configuration or deployment state unknown | Inspect Vercel project/domain configuration and restore DNS/production deployment | Velora operations owner | Vercel account access | DNS, TLS and HTTP checks against production | Production domain/hosting approval |
| Critical | Live Supabase state not verified | Project credentials and direct deployed schema access unavailable in this environment | Obtain authorised staging/production read access or Supabase backup export; diff migrations/policies/Edge Functions/cron | Database/DevOps owner | Supabase project access | Real-Schema migration replay and RPC/RLS audit | Database read approval and migration authority |
| Critical | Branch protection exact checks not inspectable | GitHub token lacks branch-protection read permission | Grant read permission or have an authorised reviewer inspect settings | Repository owner | GitHub permissions | GitHub settings review and API evidence | Independent repository owner approval |
| High | PR reconciliation incomplete | Duplicate/draft outbound branches and conflicting PR heads remain | Select one authoritative outbound implementation; rebase PR 59/71/62 and stale branches; verify all route tests | Lead engineer | Independent review | Clean branch diff, exact-SHA CI and reviewer approval | Release reviewer approval |
| High | PR 61 not reconciled | Preparation hardening branch conflicts with current main | Rebase or regenerate clean feature diff | Lead engineer | Main reconciliation | Full preparation tests and independent review | Human application-review approval |
| High | CanadaBuys fix not merged to authoritative branch | Parser and migration fixes span replay/fix branches | Merge accepted replay into a clean PR, rerun migration and Deno tests | Lead engineer | Independent review | Exact-SHA CI and isolated migration test | Data-integrity approval |
| High | PR 77 CI fixture fix not merged | Branch fixture omitted one isolated test privilege grant | Merge test fix with PR 77 or close superseded PR | Lead engineer | Independent SQL review | Re-run exact PR workflow | Independent security review |
| High | Vercel preview unavailable | Production hostname unresolved and no Vercel project credentials used | Resolve domain/deployment, create preview from exact SHA | DevOps owner | Vercel access | Preview URL, commit SHA and smoke tests | Release owner approval |
| High | Live migrations not applied | Production migration gate not satisfied | Apply only approved migrations to staging, compare to production schema, backup, then controlled release | DBA/DevOps owner | Supabase access and backup | Staging and rollback evidence | Explicit migration approval |
| High | Payment and revenue live verification absent | No Paystack or Shopify production credentials or live transaction used | Complete staging webhook and server reconciliation tests | Commerce owner | Staging secrets and isolated account | Mock/isolated webhook tests plus live read-only status | Payment owner approval |
| High | Monitoring and backup restore not verified | Supabase/Vercel operational access unavailable | Inspect retention, alerts, cron runs and perform restore test | DevOps/DB owner | Platform access | Run/backup logs and restore evidence | Operations approval |
| Medium | Opportunity/source coverage not live-verified | Country registries do not prove access or ingestion | Verify each official source in staging and classify registered/accessible/ingested/verified | Opportunity operations owner | Source permissions and rate limits | Source-run evidence and freshness checks | Source-rights approval |
| Medium | Application receipt automation not live-verified | No authorised official route test account or production submission was used | Use isolated authorised adapters and receipt fixtures; retain human handoff for declarations/signatures | Application owner | Portal test accounts and approvals | End-to-end mocked submission and receipt evidence | Human application approval |
| Medium | Shopify live merchant lifecycle not verified | No real merchant authorisation requested | Complete staging OAuth plus test merchant lifecycle | Commerce owner | Shopify test partner account | Revoke/uninstall/refresh replay tests | Merchant authorisation approval |

## Acceptance criteria status

1. Existing application build: **NOT VERIFIED** (static validation passed; no production build verified).
2. Required CI checks: **TESTED** on main source-validation commit; exact PR release checks require final branch reconciliation.
3. Critical/high security issues: **NOT VERIFIED** (no full live dependency/platform audit).
4. Migration staging realism: **TESTED** for outbound, CanadaBuys and action approval in isolated PostgreSQL; Shopify migrations passed in CI.
5. Authentication, authorization and tenant isolation: **TESTED** for representative RLS and owner-RPC scenarios.
6. Outbound suppression route enforcement: **TESTED**.
7. Route no-send regressions: **TESTED** for both send routes.
8. Duplicate/concurrent sending: **TESTED** in isolated PostgreSQL and Deno mocks.
9. Email reconciliation human decisions: **TESTED**.
10. Shopify OAuth isolated security: **TESTED** in existing CI workflows.
11. CanadaBuys tri-state/deadline behavior: **TESTED**.
12. Opportunity source evidence: **NOT VERIFIED** live.
13. Application prepared/submitted/receipt states: **NOT VERIFIED** live.
14. Payment-confirmed revenue: **NOT VERIFIED** live.
15. Vercel preview: **NOT VERIFIED**.
16. Tested rollback: **NOT VERIFIED**.
17. Monitoring, logging and recovery: **NOT VERIFIED** live.
18. No unauthorized live activity: **VERIFIED** by process scope; no live sends, applications, payments or commitments were initiated.

## Final decision

**NOT PRODUCTION READY — one or more material blockers remain.**

Production release requires: live Vercel DNS/deployment repair, Supabase staging and deployed-schema verification, clean PR reconciliation, independent reviews and exact-SHA approvals, plus explicit migration and release authorisation.

## Baseline update — 2026-12-25 23:55 UTC

- Refreshed `main`: still `977bf603ca23a3db6f5da5ac448f79ef05c1596d`; no main changes were made.
- GitHub Pages API confirms status `built`, source `main:/`, canonical URL `https://velora-intelligence-org.github.io/velora-intelligence-site/`, latest build SHA `977bf603ca23a3db6f5da5ac448f79ef05c1596d`.
- Latest scheduled site-health run `51860456658` failed in `Check GitHub Pages`: it probed the stale personal-account hostname `https://odorhenry002.github.io/velora-intelligence-site/` and received HTTP 404 on `/`. It failed before reaching later Vercel/Supabase checks. This is a verified health-check configuration defect; it does not by itself prove the configured Pages host is unavailable.
- PR #82 (`fix/site-health-pages-origin`) at `de7fbf503e928fcb798e774c2a1bc12af1b3d920` changes the health probe to the organization-owned Pages hostname and adds a source-contract regression test. It is open and mergeable. Its GitHub workflow run `51867125678` is `action_required`; do not report remote CI as passed until the run executes successfully.
- Local validation for PR #82: 35 source contracts passed; static validator checked 340 source/document files and 133 HTML pages with no reported local issues; 59 relevant Node tests passed; `git diff --check` passed.
- The Vercel production and Supabase hostnames did not resolve from the local audit environment. This is environment-level network evidence only; project configuration and live status remain unverified. Vercel CLI inspection was denied, and Supabase CLI reported no access token. No credentials were read or printed.
- PRs #79–#81 remain open at their last verified heads and no merge was performed. Their follow-up checks were not triggered because they target feature branches. At this snapshot, PR #77 still had a migration-fixture failure; see the later exact-head update below.
- Branch protection is still NOT VERIFIED. No production deployment, migration, real email, application, payment, or other external action was performed.

### Updated disposition

The confirmed stale GitHub Pages health-check target has a reviewable fix in PR #82. Retain the overall **NOT PRODUCTION READY** decision until PR #82 receives successful exact-head CI and independent review, outstanding PRs are reconciled under the required approvals, and Vercel/Supabase live deployment, migration, recovery, and monitoring gates are verified.


---

## Live baseline refresh — 2026-12-26 00:53 UTC+01:00

This section supersedes any conflicting environment-health or production-access statements above. Evidence was refreshed using the connected GitHub, Supabase and Vercel accounts. Read-only checks only; no production mutation, migration, deployment, merge, email, application, payment or external submission was performed.

### Current decision and progress

- **Final decision: NOT PRODUCTION READY.**
- **Main SHA:** `977bf603ca23a3db6f5da5ac448f79ef05c1596d` (confirmed by resolving the `main` ref).
- **Evidence progress:** 9 of the 18 bounded verification areas have at least representative code/isolated-test evidence (50%). This is a verification-progress measure, not a claim that half the product is production-ready. **Production release gates complete: 0**; production readiness remains blocked.
- Repository is public, default branch `main`; connected GitHub permission reports admin/push/maintain. Branch-protection rules and required-review configuration remain NOT VERIFIED; permissions alone do not establish protection.

### Live Vercel status

- Existing project `velora-intelligence-site`, project ID `prj_I3GYOlLZ50ktUQ78BgRI6NOBCCdV`, was found in the connected Vercel account.
- Production deployment `dpl_Bo23tMqK8nh4Wd39D9PmtaFnJAxy` reports `READY`; alias `velora-intelligence-site.vercel.app` is attached and `aliasError=null`.
- That deployment is built from commit `07430895c06faffd076fbdf27052d57cd75de446`, not current GitHub main `977bf603...`. Therefore production is live on an older commit; it is not evidence that the latest main is deployed.
- Vercel project settings report SSO protection enabled for all deployments except custom domains; verify intended access policy before any public launch. No preview deployment for the current main SHA was created or tested.
- Earlier hostname-resolution failure is not sufficient to conclude outage; the authenticated Vercel deployment record proves a READY deployment and attached alias. A real external browser smoke test remains NOT VERIFIED.

### Live Supabase state

- Project `gecptrxvdjwdtlktmmry`: `ACTIVE_HEALTHY`, PostgreSQL 17.12.0.002, `eu-west-1`.
- Live table inventory confirms RLS enabled on the inspected public tables. Relevant row counts: `job_applications` 3,272; `application_preparation_jobs` 2,359; `sector_opportunities` 62,137; `velora_action_requests` 11; `velora_portal_connectors` 14; `sector_source_registry` 91; `velora_country_catalog` 249; `sector_country_coverage` 4,233; `global_revenue_ledger` 0; `store_orders` 10.
- Application states: 2,997 queued and 275 ready for review. Preparation jobs: 2,107 queued and 252 ready; all 2,107 queued preparation jobs have `available_at` in 2099. This is an explicit deferral, not active processing.
- Opportunity status evidence: 932 `verified_open`, 79 `verified_not_open`, 1 `verified`, 61,125 `unverified`. Source existence/HTTP health is not proof of listing identity, eligibility, legal rights or an open submission window.
- Application routes: only 2 of 3,272 rows have `submission_route_verified=true`; all 3,272 have `adapter_verified=false`. All 14 portal connector rows are `manual_fallback`. No verified end-to-end adapter or receipt is established.
- Source registry: 38 healthy, 15 degraded, 9 auth_required, 21 disabled, 8 not_tested. Rights classification: 19 open_data, 2 manual_only, 5 restricted, 65 unreviewed. All 4,233 country-sector coverage rows are `not_assessed`; the 249-row country catalogue is a reference catalogue, not verified global coverage.
- All 10 store orders are `pending`; the global revenue ledger has 0 rows and commercial contracts has 0 rows. **Confirmed payments/revenue evidenced by these tables: none.** No revenue claim is made.
- Communication policy rows (3) all report `email_enabled=false`, `auto_send_enabled=false`, `auto_negotiate_enabled=false`, `approval_required_for_external_messages=true`, `max_auto_emails_per_day=0`.
- Cron inventory: 24 active and 3 inactive. `velora-email-auto-sender-5m`, `velora-application-preparer-5m`, and `velora-canadabuys-official-reconcile-daily` are inactive. Discovery/source jobs, reply monitor, stale-send reconciliation and triage refresh include active schedules. This does not prove every scheduled invocation succeeds.
- 72 Edge Functions are listed as ACTIVE. Key versions: `velora-email-auto-sender` v22, `velora-email-reply-monitor` v6, `velora-action-dispatcher` v7, `velora-application-preparer` v16, `velora-scheduled-application-preparer` v16, `paystack-webhook` v18, `velora-canadabuys-official-reconcile` v2. Function ACTIVE/version metadata is not an end-to-end health test.
- Production database does **not** contain `velora_email_suppressions` or `velora_email_delivery_review`; `velora_record_email_suppression` and `velora_decide_action_request` are absent. Migration history includes entries through `20261225002058` but not the outbound suppression migration `20261224235000` nor action-approval migration `20261225160000`. Do not apply either migration without compatible staging, backup/restore proof and explicit approval.
- Supabase advisors report leaked-password protection disabled and 10 public `SECURITY DEFINER` functions callable by authenticated users. These require function-by-function authorization review; do not blanket-revoke until legitimate callers and tenant controls are mapped.

### GitHub PR/dependency refresh

| PR | Current head / base | State and evidence | Disposition |
|---|---|---|---|
| #71 | `4841eb6331ca476cee768f5a0d1fcf4e20803899` / `main` | Draft, open. Fail-closed email pause change. Both TypeScript-only parameter and return annotations were removed from the `.mjs` helper; exact-head run 1049 passed all five jobs. | Keep paused; no current-head independent review. #81 is now a stale child; do not merge separately. |
| #73 | `3505e6ab9f6c00aa75ec031a619d510c78272eb6` / `main` | Draft, open. CanadaBuys tri-state replay plus strict date-only deadline parsing and invalid-date test; exact-head run 1045 passed. | No current-head independent review. #79 is now a stale child; do not merge separately. |
| #77 | `3f2009f1f5d6f2c077cc0ae999d7d6de8a0fb69f` / `main` | Draft, open. Includes action-request approval hardening and application execution approval gates. New PR workflow run `51869006489` is `action_required` with no jobs; local and isolated PostgreSQL tests are recorded below. | Mergeable; no fresh exact-head review. Do not merge or apply migrations; wait for permitted CI and independent review. |
| #78 | Report head before this security update: `e0b2ab3cfc923757da511695707c826ee9a387e4` / `main` | Open report PR; no exact-head checks or review at last refresh. Earlier head `757455b7...` passed run 1048. | Mergeable; keep open pending exact-head CI and independent review. |
| #79 | `11e8024d62b51edf0c3b588ee60e078af26e796a` / `replay/canadabuys-tristate-on-main` | Open, non-draft child of #73; no exact-head workflow run found. | Keep stacked; verify combined #73+#79 diff and run CI on a main-targeting candidate. |
| #80 | `480034e4e5312f50a5d53a28c9bf31a245b6d520` / `security/action-request-owner-approval-rpc` | Open child of #77; no exact-head workflow run or review recorded. | Its test-fixture grant was integrated into PR #77 at prior head `480034e4...`; now superseded, do not merge separately. |
| #81 | `6c8b32c1e1aeef483fe225270926f526ddcb8ebc` / `reconcile/outbound-safety-from-main` | Open child of #71; no exact-head workflow run or review recorded. | Keep stacked; run Node syntax and pause tests plus full source validation on the combined head. |
| #72 | `42cc812e10c25e9c56ac79a1394565191d1ebe3e` / `main` | Draft, open, mergeable=false. Read-only Grants.gov verifier. | Stop and resolve merge conflict before further review. |
| #75 | `5ff1a050d72b1bc8f1a8462f5ad1a509411ecbca` / `main` | Draft, open; pure Grants.gov status core. | Review exact diff and CI before considering follow-up. |
| #76 | `4c52fc2a9e523d900ef8be24f5b23ae209f43c1a` / PR #75 feature branch | Draft, open; depends on #75. | Keep stacked; verify request budgets, response bounds, exact identity chain and mocked tests. |
| #59 | `dde09f05c8e0d9cfe9dfb87320ea03a26f598e9e` / old base `07430895c06faffd076fbdf27052d57cd75de446` | Push run 965 passed source validation and isolated migration tests. Current head validates HTTPS evidence hosts, only uniquely matched Gmail threads, and includes mocked route/no-send and deferral-expiry tests. Review feedback/approval is on an older head. | Non-mergeable; rebase, obtain fresh exact-head review and verify deployed-schema RLS in staging before merge. |

PR #77 has an APPROVED review from `henrybaby0022` submitted 2026-12-25 22:42Z, but the PR was updated afterward; it is not an approval of the current exact head. PRs #78, #80 and #81 showed no review submissions in the refreshed review lists. Team security approval and branch-protection requirements remain NOT VERIFIED.

### Historical CI failure and resolution

Run #1027 fetched the PR #77 merge ref and failed at `tools/test-action-request-approval.sql` line 194 with `permission denied for table organization_members`. The test-fixture SELECT grant was integrated into PR #77 head `480034e4e5312f50a5d53a28c9bf31a245b6d520`; historical run 1041 then passed all five jobs. No production grant or migration was changed. A subsequent security follow-up advanced PR #77 to `3f2009f1f5d6f2c077cc0ae999d7d6de8a0fb69f`; its run `51869006489` is `action_required` with no jobs, so the new exact-head CI is not verified.

### Severity-ranked current blockers

1. **Critical — database approval/suppression controls absent in production.** Root cause: migrations are only in feature branches/main source, not deployed. Owner: database/security lead. Verify against a schema-compatible staging clone, inspect RLS/grants/triggers, run restore test, then request explicit migration approval.
2. **Critical — application submission is not operationally verified.** Root cause: zero verified adapters, only 2 route-verified records, 0 adapter-verified records, no submission authorizations/receipts. Owner: application integrations lead. Build authorized per-provider capability/rate-limit matrix and test only with portal sandboxes/mock providers; preserve human steps.
3. **High — application-preparation backlog intentionally deferred.** Root cause: 2,107 queued jobs scheduled for 2099 and preparer cron inactive. Owner: workflow lead. Diagnose source evidence and kill-switch policy; do not requeue until each linked opportunity has fresh verified-open evidence and a verified route.
4. **High — outbound email remains safely disabled but production suppression schema absent.** Root cause: suppression migration not applied; auto-sender cron inactive; policy disabled. Owner: outbound security lead. Resolve PR chain, TOCTOU suppression race, migration staging, unsubscribe/bounce handling and no-send tests before any activation request.
5. **High — production code trails GitHub main.** Root cause: Vercel production SHA `07430895...` differs from main `977bf603...`. Owner: release engineer. Reconcile source, build a preview only with approval, smoke test, and obtain separate explicit deployment approval.
6. **High — SECURITY DEFINER grants and Auth hardening.** Root cause: 10 authenticated-executable SECURITY DEFINER advisories and leaked-password protection disabled. Owner: database/security lead. Review each signature, caller, search_path, tenant predicate and execute grant; test legitimate/unauthorized calls before any migration or Auth setting change.
7. **High — PR dependency graph and reviews incomplete.** Root cause: stacked PRs #73/#79, #77/#80, #71/#81 plus overlapping outbound PRs; exact-head independent approvals absent. Owner: engineering lead/reviewers. Produce one authoritative branch per capability, rerun exact-head CI, verify branch protection and obtain required independent reviews.
8. **Medium — source registry and global coverage are mostly unassessed.** Root cause: 65/91 sources have unreviewed rights; 8 not tested, 15 degraded, 9 auth-required; all 4,233 coverage rows not_assessed. Owner: source operations lead. Record official terms, rights, rate limits, authentication and successful ingestion evidence before marking any country-sector verified.
9. **Medium — revenue is not demonstrated.** Root cause: 10 store orders pending, revenue ledger empty, no commercial contracts. Owner: commercial operations lead. Validate a test payment flow in an isolated provider account; count revenue only after verified provider settlement and matching ledger receipt.

### Operational readiness and performance

- 20 applications/minute is an aspiration only. No staging benchmark or provider-specific submission quota has been measured; safe submission throughput is **NOT VERIFIED**. Do not use this target to justify bulk submission or bypasses.
- Discovery/source cron schedules are active, but job completion, provider quota, latency, queue drain rate, and failure/retry metrics were not benchmarked in this refresh.
- Backup retention, point-in-time recovery configuration, and restore success remain NOT VERIFIED. No backup or restore operation was performed.
- Monitoring/log alert delivery and incident/recovery runbooks remain NOT VERIFIED; cron active flags and Supabase advisor checks are not a substitute.
- No production preview was created. Existing production deployment is READY but on an older commit; do not promote current main without explicit approval.
- No new cost was incurred. Existing platform usage/billing limits still need owner confirmation before any load test or preview/deployment.

### Release milestones and approvals

1. **Security/data integrity:** resolve #77/#80 on one exact branch; run complete PostgreSQL 17 and Deno/Node suites; audit all SECURITY DEFINER grants; stage suppression/action-approval migrations against a realistic schema and policies; verify rollback/restore. Acceptance: all negative and positive tenant tests pass, no unexplained privilege path, no production mutation.
2. **Opportunity/application integrity:** prove official listing identity, status and deadline freshness; verify eligibility separately; implement provider-specific rate-limit and portal-policy records; test adapters with mock/sandbox providers. Acceptance: 100% of test cases distinguish prepared, human handoff, submitted and receipt-confirmed; no false receipts.
3. **Outbound safety:** reconcile #71/#81/#59; eliminate suppression TOCTOU window as far as DB/provider boundary permits; keep sender policy disabled. Acceptance: suppression and DNC blocks pass concurrent tests; no-send dry run produces zero provider calls; uncertainty never auto-retries.
4. **Commerce and revenue:** test Paystack/Shopify webhook signatures, replay/idempotency, refund and ledger reconciliation in isolated provider environments. Acceptance: pending is never counted as paid; settlement maps to one receipt/ledger entry.
5. **Release candidate:** resolve PR graph, exact-head CI, independent approvals and branch protection; preview from a specific SHA with smoke/E2E evidence; backup/restore and rollback rehearsal. Acceptance: owner approves each specific merge, migration and production deployment separately.
6. **Performance:** benchmark discovery, deduplication, preparation and each permitted submission channel separately with mock/sandbox traffic. Acceptance: report measured p50/p95, throughput, error rate, queue growth, provider limits and cost; do not publish a global 20/minute claim unless every relevant route independently sustains it lawfully.

**Outstanding owner approvals:** none are requested by this report for merges, migrations, deployment, policy enablement, external sends/submissions, payment actions or spending. Each requires separate explicit approval at its own gate.


### Additional production SECURITY DEFINER and receipt-integrity review — 2026-12-26

A read-only query enumerated all public SECURITY DEFINER functions and effective EXECUTE privileges. Ten are executable by `authenticated` (the Supabase advisor count is therefore confirmed). All ten have an explicit pinned `search_path` (the reviewed functions use an empty path) and the inspected definitions derive the caller from `auth.uid()` and apply workspace membership, user ownership, or active worker-lease checks before accessing/mutating rows:

- `record_sector_source_run`: checks authenticated identity and `private.is_org_member(p_organization_id)`, validates counts/status/idempotency and inserts a workspace-scoped run.
- `velora_claim_browser_application_tasks` and `velora_claim_submission_tasks`: require signed-in user, enabled user profile, own workspace/application/case, bounded batch size (max 3), verified route fields and skip locked claims; their task payloads explicitly set `submission_allowed=false`.
- `velora_get_preparation_queue_metrics`: verifies workspace membership before returning queue counts.
- `velora_heartbeat_browser_application_task` and `velora_heartbeat_submission_task`: require a running task, matching worker lease and workspace membership.
- `velora_report_browser_application_task` and `velora_report_submission_task`: require the caller's active worker lease and owned application/case; uncertain outcomes block automatic retry.
- `velora_sync_submission_case_documents` and `velora_sync_submission_cases`: require authenticated identity and filter source rows by the caller's ownership.

This is a **review finding, not proof of an exploitable tenant escape**. However, authenticated execution of SECURITY DEFINER worker/report functions is a powerful capability. Retain only if each browser/desktop worker is intentionally user-authenticated; otherwise move execution to a trusted service-role gateway and revoke authenticated EXECUTE after updating callers. Do not blanket-revoke: the current UI/worker may depend on these RPCs.

**Receipt-integrity concern requiring a code-level fix before production claims:** `velora_report_browser_application_task` and `velora_report_submission_task` accept `receipt_detected` when the caller supplies any non-empty confirmation reference or HTTPS confirmation URL. The functions record that as `receipt_detected`, but do not query the external portal or cryptographically validate the evidence. Therefore this status is an agent-reported receipt candidate, not an independently confirmed employer/agency receipt. Downstream reporting must not count it as confirmed until a separate evidence-validation/review step verifies the provider reference/URL and links it to the exact submission. The same rule applies to UI labels and metrics. This has not been changed in production.

The live advisor also reports leaked-password protection disabled. This is an Auth configuration hardening item; changing it is an account-level setting change and was not performed.

### CI status for this report update

PR #78 head is now `40d3b9467b834848d4fccdd5e1e54fd3d09dbbc2`. Its source-validation workflow run #1038 (`51867250286`) was queued/in progress when last checked; the PostgreSQL job had not started. No green result is claimed until all jobs complete.


### Remaining PR graph corrections — live GitHub refresh

A second PR metadata refresh corrects the historical PR table above:

- **#57** is still open/draft, base SHA `07430895c06faffd076fbdf27052d57cd75de446`, head `c999c07c8c55405f5a05139fd79a9dba2aa69d80`; it is documentation-only and mergeable=false.
- **#58** is still open/draft, same stale base SHA `07430895...`, head `18bdb94d065d1dd9742e1dd130faa1863b27b55d`; it overlaps outbound implementation and mergeable=false.
- **#59** is still open/draft, same stale base SHA `07430895...`, head `dde09f05c8e0d9cfe9dfb87320ea03a26f598e9e`; 185 commits, 20 files, 2,706 additions, mergeable=false. Do not treat it as a current-main release candidate; #70 already reconciled outbound safety to main.
- **#61** is still open/draft, same stale base SHA `07430895...`, head `0c53f8339e19e37cda711cbd12b464143e86dfbe`; preparation hardening, mergeable=false. Its older CI success does not validate current main or current production.
- **#60** is closed/merged. Its Shopify OAuth code passed recorded CI and was merged, but production callback/RPC migration and merchant authorization remain absent; the live production project still lists the callback function as not deployed in earlier evidence, which must be refreshed before any activation.
- **#70** is closed/merged into main at `977bf603ca23a3db6f5da5ac448f79ef05c1596d`. It is the authoritative outbound-safety reconciliation baseline; #71 is the follow-up pause hardening branch.
- **#78** report PR is open, non-draft, base `main` at `977bf603...`, head `da73edb178016d5c85298bb63a5043217fa1ad65`, six commits ahead and zero behind by commit comparison. GitHub now reports mergeable=true. It has no review submissions or inline review threads.
- Workflow #1038 (`51867250286`) completed **5/5 jobs successfully**, including PostgreSQL migration/concurrency, Shopify Vault runtime, Shopify migration, Shopify OAuth E2E and source validation. The run was associated with the report branch commit before the final documentation-only audit addendum; the current report head `da73edb...` has no separately associated run. No production or deployment behavior is covered by this documentation PR check.

The stale PRs #57/#58/#59/#61 must be explicitly reconciled against current main before any release decision. Their mergeable=false state is consistent with stale base/conflict risk; do not merge or close them automatically.

### Session verification addendum — 2026-12-25 23:57 UTC

- PR #78 report head is now `b2f63444b8653c1d4dae1330989766cf0403d748`. The latest associated run `51867331630` completed successfully across all five jobs (source, PostgreSQL migration, Shopify Vault runtime, Shopify migration and Shopify OAuth E2E). This is documentation-branch CI evidence; it does not verify production or validate later commits.
- PR #82 health-check fix remains open at `de7fbf503e928fcb798e774c2a1bc12af1b3d920`, mergeable, with no review and no completed checks. Its workflow run `51867125678` is `action_required` with no jobs. Local source contracts (35), static validation (340 files/133 HTML pages), relevant Node tests (59), and whitespace checks passed. Do not report PR #82 CI as green.
- GitHub secret-scanning API returned zero open repository alerts. Code-scanning alerts could not be listed because the endpoint returned 404 (`no analysis found`); CodeQL coverage is therefore NOT VERIFIED. Local static validation checks only obvious secret literals and is not a substitute for platform secret scanning.
- The repository-owner-authored Vercel and Supabase live findings above are retained as recorded evidence. This execution session could not independently reproduce those account-level queries: Vercel CLI execution was permission-gated, and Supabase CLI reported that no access token was present. Treat those records as owner-reported until the relevant query/log exports are attached or independently repeated with approved access.
- Deno/Shopify reruns from this session were blocked because installing/executing the external Deno package was not approved. Earlier exact test evidence remains limited to the previously recorded runs; no new Deno result is claimed here.
- Main remains `977bf603ca23a3db6f5da5ac448f79ef05c1596d`. No PR was merged; no production database, deployment, sending, application or payment action was performed.
---

## Live audit continuation — 2026-12-26

This continuation supersedes earlier statements in this report where newer connected-account evidence differs. Production inspection was read-only. No production migration, deployment, PR merge, live email, application submission, payment, purchase or external commitment was performed.

### Executive status

- **Decision: NOT PRODUCTION READY.**
- **Main:** 977bf603ca23a3db6f5da5ac448f79ef05c1596d.
- **Evidence coverage:** retain the report's 56% evidence-coverage measure (10 of 18 acceptance areas have at least representative evidence). This is not a product-completion or production-readiness percentage. **Release gates passed: 0 of 8.**
- **Repository:** 23 open PRs and 57 closed PRs. Main source validation and the current action-approval migration CI are green; multiple follow-up branches still lack exact-head CI or review.
- **No staging Supabase branch is available** in the connected project. Isolated PostgreSQL CI is useful evidence, but does not replace a realistic staging copy of deployed schema, roles, RLS, extensions, Vault and policies.

### GitHub and hosting — refreshed

- Main source validation run **1006** passed at the exact main SHA. Static validation checked 340 source/document files and 133 HTML pages.
- Push-triggered Pages deployment run **259** passed. Push-triggered website health run **979** passed. Scheduled health run **981** failed.
- The scheduled health log proves the failing request was the legacy personal-account Pages URL: https://odorhenry002.github.io/velora-intelligence-site/. The root returned HTTP 404 and the workflow stopped before its later host checks. This identifies a stale health-check target; it does not prove the configured organization Pages host is down.
- PR **#82** changes the health-check base URL to https://velora-intelligence-org.github.io/velora-intelligence-site and adds a source-contract test. Current head de7fbf503e928fcb798e774c2a1bc12af1b3d920; run **1036** is action_required with no job result; no review is recorded. Do not call the fix verified until the exact-head workflow runs and passes.
- Vercel project velora-intelligence-site is accessible on the Hobby plan. Production deployment dpl_Bo23tMqK8nh4Wd39D9PmtaFnJAxy reports **READY**, with alias velora-intelligence-site.vercel.app and no alias error. It runs commit 07430895c06faffd076fbdf27052d57cd75de446, while main is 977bf603ca23a3db6f5da5ac448f79ef05c1596d: main is **133 commits ahead** of the deployed production SHA. No preview for current main was created or tested.
- Vercel project settings report SSO protection for all deployments except custom domains. The vercel.app production alias is not a custom domain; confirm the intended public-access policy before release. An external anonymous browser smoke test remains NOT VERIFIED.
- Branch-protection rules and required-review settings remain NOT VERIFIED. Repository admin permission is not proof of branch protection.

### Live Supabase inventory and controls

- Project gecptrxvdjwdtlktmmry: **ACTIVE_HEALTHY**, PostgreSQL 17.12, eu-west-1.
- Live inventory: **154 applied migrations**, **150 public tables**, **72 ACTIVE Edge Functions**, and **27 cron jobs (24 active, 3 inactive)**. Latest recorded migration is 20261225002058.
- The inspected public table inventory has RLS enabled throughout. Supabase security advisors also report 15 RLS-enabled tables with no policies; the affected tables have no direct anon or authenticated table grants in the live grant inventory, so they remain default-deny for those API roles. Do not add policies merely to silence the advisor.
- Security advisor findings: 10 authenticated-executable SECURITY DEFINER functions and leaked-password protection disabled. The sampled function definitions use an empty/pinned search path and identity, tenant-membership or worker-ownership checks; nevertheless, each function still needs a signature-by-signature authorization test. Do not blanket-revoke legitimate worker RPCs. Leaked-password protection needs an explicit Auth/security change and is not enabled by this audit.
- Performance advisor findings: 41 unindexed foreign keys and 332 unused-index notices. Health advisor returned no lints. These are prioritization inputs, not automatic permission to add/drop indexes; measure query plans and workload first.
- Cron history over the last 24 hours: **3,740 runs; 3,115 succeeded; 625 failed** (16.7% failed). Of the failures, **614 were “job startup timeout”** and 11 were SQL statement timeouts. Startup-timeout failures occurred between 11:31Z and 16:59Z; later runs for many schedules succeeded, with latest observed runs around 23:57Z. Root cause of the startup-timeout cluster is NOT VERIFIED. Statement timeouts also identify queries requiring plan/volume review. A schedule being active is not proof that every invocation succeeds.
- Inactive schedules include velora-email-auto-sender-5m, velora-application-preparer-5m, and velora-canadabuys-official-reconcile-daily.

### Opportunity, application, source and revenue evidence

- sector_opportunities: **62,137** rows. Current status/source verification groups: 907 source-verified and verified-open; 79 source-verified and verified-not-open; 4,202 source-verified but current status unverified; 56,923 source-unverified and current status unverified; 26 other mismatched/ambiguous combinations. Only the 907 verified-open rows currently meet the basic source/status evidence combination; eligibility and a permitted submission route remain separate checks.
- sector_source_registry: **91** rows. Health: 38 healthy, 15 degraded, 9 auth-required, 21 disabled, 8 not-tested. Rights: 19 open-data, 2 manual-only, 5 restricted, 65 unreviewed. A healthy endpoint is not proof of permission to ingest every field or submit through that platform.
- sector_country_coverage: **4,233** rows, all not_assessed. The 249-country reference catalogue and populated coverage rows do not establish verified global coverage.
- job_applications: **3,272** rows (2,997 queued; 275 ready for review). Only **2** have submission_route_verified=true; **0** have adapter_verified=true. The 14 portal connector records are disabled and marked manual_fallback.
- application_preparation_jobs: 2,107 queued and 252 ready. All 2,107 queued jobs have available_at in 2099. The preparation setting is disabled and its scheduled preparer is inactive. The deployed scheduled worker clamps each batch to one job. Preparation is not currently operating at a demonstrated throughput; **20 applications/minute is NOT BENCHMARKED and is not a safe-capacity claim**.
- velora_portal_submission_attempts: one automated-mode row with status unknown. This is not a confirmed submission or receipt. Confirmed application submissions and receipts evidenced in this audit: **0**.
- Communication policy is disabled for email, auto-send and auto-negotiation; external messages require approval. The auto-sender cron is inactive. The deployed dispatcher is v7 and the deployed auto-sender is v22; neither deployed source contains the new shared suppression-table/RPC integration. The production database does not contain velora_email_suppressions or velora_decide_action_request. Six action requests are marked executed and five send_uncertain; these states are not independently verified delivery receipts and are not counted as confirmed messages.
- The production velora_action_requests table still grants UPDATE to authenticated and retains the workspace-owner UPDATE policy. The proposed velora_decide_action_request RPC and guard trigger are absent. This is a **critical authorization blocker**: client-side approval is not enough. PR #77 contains the remediation migration but it is not deployed.
- store_orders: 10 rows, all pending. global_revenue_ledger: 0 rows. Confirmed paid orders and verified revenue evidenced by these tables: **0**. Paystack webhook v18 is deployed and verifies HMAC signatures, but that is not proof of a successful settlement. Shopify OAuth CI is present; no live merchant authorization or paid order was tested.

### Production-vs-staging migration evidence

- Production has applied migrations through 20261225002058; it does not contain the outbound suppression table/RPC or the action-request approval RPC/trigger.
- PR #77's migration is 20261225160000_enforce_action_request_owner_decisions.sql. Its isolated PostgreSQL harness initially failed because the fixture lacked organization_members SELECT. The grant was integrated at prior PR #77 head `480034e4...`, where all five jobs in run **1041** passed, including the owner-approval privilege-boundary test, PostgreSQL migration tests, source validation, Shopify migration and Vault/OAuth E2E. The latest PR #77 head and CI state are recorded below.
- This is isolated PostgreSQL CI evidence, not a production migration or a schema-identical Supabase staging rehearsal. No Supabase branch/staging environment was returned. Production migration, restore and rollback remain blocked pending a realistic staging environment, backup/restore evidence and your explicit migration approval.

### Current open PR inventory (23)

“Checks” below refer to the latest run found for the stated head; historical success on a stale base does not satisfy a new exact-head gate. Review means a current-head independent approval, not merely any historical review.

| PR | Branch → base / dependency | Exact head SHA | Checks / review | Merge state and disposition |
|---|---|---|---|---|
| #78 | docs/velora-finalisation-readiness-report → main | 757455b7b6d56725509ddd2bb5d9301d87deb665 | Run 1048 all five jobs success; no review | Mergeable; keep as authoritative report PR. |
| #82 | fix/site-health-pages-origin → main | de7fbf503e928fcb798e774c2a1bc12af1b3d920 | Run 1036 action_required; no review | Mergeable; wait for exact-head CI and independent review. |
| #81 | fix/outbound-email-pause-mjs → #71 at old head a421fb394c8996560922bf9ddc81f5f4733f3b5c | 6c8b32c1e1aeef483fe225270926f526ddcb8ebc | No run; no review | Now stale/non-mergeable after the fix was integrated into #71; retain, do not merge separately. |
| #80 | fix/action-request-owner-approval-test → #77 at old head 33b18679c5fb25d1f734a1872205604f3acd307e | 480034e4e5312f50a5d53a28c9bf31a245b6d520 | No separate run/review | Same fix is now in #77 head; #80 is stale/non-mergeable; do not merge separately. |
| #79 | fix/canadabuys-deadline-parser → #73 at old head ef5854434370881f8ca19197c0cf808a0eb71502 | 11e8024d62b51edf0c3b588ee60e078af26e796a | No run; no review | Now stale/non-mergeable after parser fix was integrated into #73; do not merge separately. |
| #77 | security/action-request-owner-approval-rpc → main | 3f2009f1f5d6f2c077cc0ae999d7d6de8a0fb69f | Run 51869006489 action_required, no jobs; local Node and isolated PostgreSQL approval tests pass; no fresh review | Mergeable; still draft. CI and independent review remain outstanding; do not merge. |
| #71 | reconcile/outbound-safety-from-main → main | 4841eb6331ca476cee768f5a0d1fcf4e20803899 | Push run 1049 all five jobs success; no review | Mergeable; both .mjs TypeScript annotations removed; keep email paused pending security review. |
| #72 | feat/grantsgov-readonly-status-verifier → main | 42cc812e10c25e9c56ac79a1394565191d1ebe3e | No run; no review | Non-mergeable conflict; stop pending conflict resolution and review. |
| #76 | feature/grantsgov-readonly-api-adapter → #75 at 5ff1a050d72b1bc8f1a8462f5ad1a509411ecbca | 4c52fc2a9e523d900ef8be24f5b23ae209f43c1a | Run 1020 success; no review | Mergeable child; retain stacked until #75 reviewed and combined diff checked. |
| #75 | feature/grantsgov-readonly-status-verifier → main | 5ff1a050d72b1bc8f1a8462f5ad1a509411ecbca | Run 1016 success; no review | Mergeable; draft; review read-only identity, request budget and freshness semantics. |
| #73 | replay/canadabuys-tristate-on-main → main | 3505e6ab9f6c00aa75ec031a619d510c78272eb6 | Push run 1045 success; no review | Mergeable; date-only parser validates calendar dates and tests malformed dates. |
| #59 | audit/outbound-email-safety-implementation → main at old base 07430895c06faffd076fbdf27052d57cd75de446 | dde09f05c8e0d9cfe9dfb87320ea03a26f598e9e | Push run 965 source validation + isolated migration tests success; no PR-triggered run or current-head review. | Non-mergeable; current code addresses URL/thread ambiguity and has mock route/expiry tests; realistic RLS staging and fresh review still required. |
| #65 | reconcile/canadabuys-on-latest-outbound-safety → #59 at 09bc33a0af7a9f47503d6e89ac97d4711ae8ec8b | 4e364e710e9c67299c18154410c38297b9cf0463 | No run/review | Mergeable child of stale outbound branch; reconcile after #59 disposition. |
| #66 | integration/milestone5-current-main → main at old base dcaccdb013f43c649c19e00a700106dd510a27ae | f811c69d7300ba9753f8b39d54e7ee3291f77066 | Run 964 success; no review | Non-mergeable; rebase/reconcile and independently review provider fallback and evidence rules. |
| #67 | fix/worldbank-registry-permission-gate → main at old base dcaccdb013f43c649c19e00a700106dd510a27ae | fffad621afb0168b2aefc5881666ced0b823b1d8 | Run 962 success; no review | Non-mergeable; rebase and verify source-rights enforcement before merge. |
| #64 | design/evidence-based-current-status-verifier → main at old base dcaccdb013f43c649c19e00a700106dd510a27ae | af92b5c973fec14f5e8dcd6934a6d3d5cd094450 | Run 954 success; no review | Mergeable but stale-base; documentation contract only; reconcile with actual implementation. |
| #61 | milestone-5/preparation-provider-hardening → main at old base 07430895c06faffd076fbdf27052d57cd75de446 | 0c53f8339e19e37cda711cbd12b464143e86dfbe | Run 863 success; no review | Non-mergeable; reconcile with #66 and current main; preparation remains disabled. |
| #56 | fix/remote-feed-rights-gates → main at old base 07430895c06faffd076fbdf27052d57cd75de446 | 7e22dc436aaf0f362ee6b3109a971f7c56bb3b69 | Run 718 success; no review | Mergeable but stale-base; review source-rights matrix and re-run on current main. |
| #58 | feature/outbound-email-enforcement → main at old base 07430895c06faffd076fbdf27052d57cd75de446 | 18bdb94d065d1dd9742e1dd130faa1863b27b55d | Run 717 failed; no review | Non-mergeable duplicate outbound implementation; do not merge. |
| #57 | audit/outbound-email-safety-controls → main at old base 07430895c06faffd076fbdf27052d57cd75de446 | c999c07c8c55405f5a05139fd79a9dba2aa69d80 | Run 714 success; no review | Non-mergeable duplicate/predecessor; retain history, do not merge separately. |
| #16 | build/phase-b-c-d-revenue-operations → main at old base b72793414faa946212eff0ef88654f5d61e4e286 | 3cdf7d087b25586b4610e6001d22b28f07460f88 | Run 590 failed; no review | Non-mergeable stale planning PR; reconcile or leave pending owner disposition. |
| #15 | fix/source-contract-owner-check-regex → main at old base b72793414faa946212eff0ef88654f5d61e4e286 | 4cf845b05b8e39d8896897331954b85b545a5c4d | Run 587 success; no review | Non-mergeable stale test fix; verify whether still needed on current main. |
| #7 | feat/velora-playwright-desktop-agent → main at old base 2061e335736154ae195f02d2b0de3e5ae5d82fe5 | 1df78b2861c3dbe85fcea07df7dbe343b4daf110 | Source and desktop-agent workflows failed (runs 474 and 20); no review | Non-mergeable stale branch; keep human final-submit controls; re-audit before any use. |

Recent relevant closed PRs: #70 (outbound safety reconciliation) merged into main at 977bf603; #60 (Shopify OAuth/Vault) merged with recorded checks; #62/#63 and #68 were closed unmerged as predecessors/superseded work. No closed PR was reopened or altered by this audit.

### Safe feature-branch repairs completed during this audit

1. PR #71 branch received commit c2799988d2f96e7406661d876523c01f42313b21, removing TypeScript-only type syntax from email-automation-pause.mjs. This addresses the exact TypeScript parser error from failed run 1033. Push run 1043 was queued at the last check; **not yet verified green**.
2. PR #73 branch received commits d9075c98ae4f6710a7df6c5960c79fa44e6f0d3c and 3505e6ab9f6c00aa75ec031a619d510c78272eb6. The CanadaBuys date-only parser now validates the calendar date and maps valid dates using the documented UTC-0500 assumption; tests cover a valid date-only value and an invalid calendar date. Push run 1045 was queued at the last check; **not yet verified green**.
3. PR #77 contains the test-fixture SELECT grant previously isolated in child PR #80 and the later application execution approval-gate fix at `3f2009f1f5d6f2c077cc0ae999d7d6de8a0fb69f`. Historical head `480034e4...` passed run 1041; new head CI `51869006489` is `action_required` with no jobs. No production grant or migration was changed.
4. No PR was merged, no migration applied, and no deployment performed. PRs #79, #80 and #81 are now stale child branches after their fixes were integrated into parent branches; do not merge them separately.

### Severity-ranked blockers and release gates

| Severity | Blocker / root cause | Required fix and verification | Owner / dependency / approval |
|---|---|---|---|
| Critical | Production still permits direct authenticated UPDATE on velora_action_requests; the owner-decision RPC/trigger exists only in PR #77. | Obtain permitted exact-head CI and fresh review; test direct UPDATE denial, owner/member/outsider decisions, insert guard and race behavior on realistic staging; verify backup/restore and rollback. | Database/security lead; staging + reviewer; explicit migration approval required. |
| Critical | Outbound suppression schema and route-level suppression enforcement absent from production; live policy is disabled. | Reconcile #71/#59; address #59 review feedback; stage suppression migration against actual RLS and concurrency; test both send routes with mocked provider and zero-send cases. | Outbound security lead; #71/#59; keep email disabled; explicit approval required before any enablement. |
| High | Production Vercel deployment is 133 commits behind main; current main has no preview. | Reconcile code; obtain preview approval; smoke/E2E test exact SHA and access policy; record preview URL/logs. | Release engineer; branch reviews and CI; separate deployment approval. |
| High | GitHub Pages scheduled health check probes a stale personal URL. | Run and pass PR #82 exact-head workflow; confirm organization Pages host returns expected pages. | CI/release owner; #82; independent review. |
| High | 625/3,740 cron runs failed in 24h, mainly startup timeouts; 11 statement timeouts. | Inspect scheduler/platform event logs and slow SQL plans; measure job startup, DB load, timeouts, retries and queue growth over a clean 24-hour window. | Operations/database lead; no production tuning until evidence and cost are reviewed. |
| High | Application preparation disabled; 2,107 jobs deferred to 2099; only 2 route-verified rows and zero verified adapters. | Revalidate linked listings, eligibility and route; run mock/sandbox tests; establish provider-specific legal limits and per-channel benchmarks. | Application integrations lead; no live activation without approval. |
| High | No verified portal adapters or confirmed submission receipts. | Provider-by-provider official-route capability review; sandbox/mock tests; preserve CAPTCHA/MFA/signature and final-submit human gates. | Integrations lead; no live submissions during testing. |
| High | No Supabase staging branch, backup/restore evidence or rollback rehearsal. | Create/identify a cost-approved isolated staging environment with realistic schema/RLS/Vault; test restore and migration rollback. | Database/release owner; explicit cost and migration approval. |
| Medium | 65/91 source records have unreviewed rights; all 4,233 country-sector coverage rows are not_assessed. | Review terms, allowed fields, auth, rate limits and source freshness; only then mark rights and coverage verified. | Source operations lead; source owner review. |
| Medium | Leaked-password protection disabled; 10 SECURITY DEFINER advisories. | Enable breached-password protection after owner approval; complete function-by-function privilege/tenant tests; do not blanket-revoke. | Security/Auth owner; explicit Auth configuration approval. |
| Medium | 41 unindexed FKs and 332 unused-index advisories; 11 statement timeouts. | Use EXPLAIN/ANALYZE on real slow queries, then add/drop indexes only with measured benefit and migration review. | Database performance owner; staging validation. |
| High | No verified paid orders or revenue evidence. | Reconcile provider settlement signatures, orders and ledger idempotently; keep pending distinct from paid. | Commerce/finance owner; isolated provider test and explicit financial approval. |

### Final release recommendation

Keep the production application-preparation and external-email controls disabled. Do not enable auto-submission or claim 20 applications/minute. The current evidence supports a live opportunity/source database and scheduled discovery activity, but not a verified end-to-end application-submission, email-delivery, payment-revenue or globally verified source network.

Next milestone is **security-first staging**, not deployment: obtain a realistic isolated Supabase environment and backup/restore evidence; complete exact-head review/CI for #77, #71, #73 and #82; resolve outbound suppression; then stage the complete migration chain. Only after all gates pass should separate approvals be requested for specific merges, migrations and production deployment.

### Post-append exact-head verification

- PR #78 report branch head 757455b7b6d56725509ddd2bb5d9301d87deb665 passed run **1048** across all five jobs (source validation, PostgreSQL migration test, Shopify OAuth E2E, Shopify migration and Vault runtime). No review is recorded.
- PR #71 initially failed run 1043 because the return-type annotation remained after the parameter annotation was removed. The follow-up commit 4841eb6331ca476cee768f5a0d1fcf4e20803899 removed the remaining return annotation; exact-head run **1049 passed all five jobs**. The email pause remains in force; no review or merge has occurred.
- PR #73 exact-head run **1045 passed** after the strict date-only parser and invalid-date test were integrated.
- PR #59 current head has push run **965 success** for source validation and the isolated migration harness. Its current source contains strict HTTPS host validation, unique-only Gmail thread linking, mocked provider no-send tests and temporary-deferral expiry coverage. The old review comments were left on an earlier head, and no current-head review is recorded. Realistic deployed-RLS staging remains outstanding.
- PR #77 head `480034e4...` passed run **1041**; its later head `3f2009f1...` has run `51869006489` action_required with no jobs. The recorded approval predates both the latest changes; a fresh exact-head independent review is required.
- PR #82 remains action_required with no job result or review. Its Pages hostname correction is not yet verified.

### Additional Edge Function authentication scan

- All 72 deployed Edge Functions were inventoried. **32 have verify_jwt=false**.
- Static inspection of all 32 found an alternate detectable gate in each: a server-held secret wrapper, authenticated-user validation, signed webhook/HMAC verification, or one-time OAuth-state validation. No secret values were read or printed.
- This is static source evidence only. It does not replace runtime unauthenticated/forged-token tests, tenant-isolation tests, CORS/SSRF testing or a penetration test. Keep the 32 endpoints in the explicit security-test matrix; do not treat verify_jwt=false as inherently safe or inherently vulnerable.

### Security approval-gate follow-up — 2026-12-26

- PR #77's current exact head is `3f2009f1f5d6f2c077cc0ae999d7d6de8a0fb69f`. It remains draft and open. The associated workflow run `51869006489` is `action_required` with no jobs; no exact-head remote CI or review is claimed.
- **HIGH — action approval authority:** the PR's existing `20261225160000_enforce_action_request_owner_decisions.sql` blocks client-supplied approved/executed action inserts and revokes direct authenticated UPDATE, leaving owner decisions to the narrow owner-checked RPC. The fixture's local PostgreSQL 17 test passed, including rejection of a member's direct approval and forged insert. Production still has the old policy until an approved migration is deployed.
- **HIGH — browser application execution:** new migration `20261225170000_require_owner_approval_for_application_tasks.sql` moves eligible legacy queued/running unapproved jobs to `waiting_human`, creates new browser tasks in that state, and requires both `approved_by` and `approved_at` in the atomic claim. The browser queue only enables automatic submission when those approval stamps are returned with the claimed job.
- **MEDIUM — unified submission execution:** the same migration places new unified submission tasks in `waiting_human` and requires approval stamps before claim. Reviewed tasks remain on the existing owner/admin approval endpoint and audit path.
- Verification on this head: 25 browser-extension/approval contract tests passed; 34 source contracts passed; static validation checked 344 files and 133 HTML pages with no reported broken local links, duplicate IDs, inline syntax errors or obvious secret literals; both owner-approval SQL harnesses passed against isolated PostgreSQL 17 databases. `git diff --check` passed.
- These are local/isolated test results, not staging or production verification. The approval-gate migration has not been applied to production; there is no realistic Supabase clone/restore evidence. Deno was not installed locally, and the remote PR workflow is action_required, so Edge Function type-checking and CI are **NOT VERIFIED**. Production action permissions remain a critical blocker; the new queue protections are implemented/tested locally but not staging- or production-verified.
- The readiness report PR #78 was at `e0b2ab3cfc923757da511695707c826ee9a387e4` immediately before this report update; its exact-head status check list was empty and it had no review. Earlier run 1048 was on report head `757455b7...` and is not current-head evidence.

### Next-step operations investigation — read-only production diagnostics

- Supabase development branch inventory is empty. No staging branch or separate staging project is available through the connected project. Creating a Supabase development branch can incur hourly compute charges; no branch was created because no cost approval was supplied. This is an explicit blocker for realistic migration/RLS/restore rehearsal.
- Fresh 24-hour cron ledger query: **3,736 runs; 3,111 succeeded; 625 failed; 0 still running** (16.7% failure). Failures separate into **614 job-startup timeouts across 23 jobs** and **11 statement timeouts across 3 jobs**. Startup timeouts clustered from 2026-12-25 11:31 UTC through 16:59 UTC. The broad multi-job pattern is consistent with a shared scheduler/compute startup incident, but platform root cause is NOT VERIFIED from available logs.
- Cron run details show jobs later resumed successfully: UK procurement response processing job 28 had 606 successes and 114 startup timeouts; global work application queue job 16 had 234 successes and 54 startup timeouts; Grants.gov enrichment job 10 had 242 successes and 46 startup timeouts. Email auto-sender job 15 is inactive; its historical failures are not evidence of a live sender.
- The 11 statement-timeout failures are concentrated in three database tasks: opportunity review enqueue (job 8), revenue pipeline sync (job 18), and CanadaBuys triage refresh (job 34). Their SQL definitions show anti-join/deduplication work over sector_opportunities/automation_jobs and broad UPDATE joins for triage refresh. The exact expensive plan and safe rewrite still require staging load tests.
- Production table estimates: sector_opportunities ~62,168 live rows / 249 MB; automation_jobs ~3,977 live rows / 31 MB; automation_job_events ~5,986 / 2.4 MB.
- Read-only EXPLAIN (no ANALYZE, no data mutation) for the opportunity source-verification count uses an index-only scan on sector_opportunities_source_verification_probe_idx. A representative automation job claim candidate query instead uses a sequential scan on automation_jobs (estimated 584 rows) followed by sort. This is a concrete optimization candidate, not proof that a new index is beneficial; benchmark alternative index shapes on staging and measure write overhead before proposing a migration.
- Sample PostgREST timeout logs include the source-verification count over sector_opportunities and the worker claim RPC/private.claim_automation_jobs. No EXPLAIN ANALYZE or production query tuning was run.
- No cron schedules, database functions, indexes, timeouts, queue states, secrets, Auth settings or production data were changed during this investigation.

### Next safe engineering sequence

1. Obtain explicit approval for any Supabase staging compute cost, then create an isolated development branch (production data is not copied automatically) or use an already-funded isolated staging project. Do not assume the branch has production data; build a schema/RLS/role/Vault-equivalent fixture and seed only synthetic records.
2. Reproduce the 3 statement-timeout functions and worker claim path with representative synthetic volumes and concurrency. Capture EXPLAIN (ANALYZE, BUFFERS) only in staging; compare index candidates, lock waits, execution time, WAL/write amplification and queue lag.
3. Inspect Supabase platform/compute events for the 614 clustered startup timeouts; correlate with CPU/memory/connection saturation and scheduled-job overlap. Do not raise timeouts or reschedule production jobs without evidence and explicit approval.
4. Run backup/restore and migration rollback drills in the isolated environment. Keep production migrations and deployment gated on separate approval.



---

## Live baseline refresh — 2026-12-26 (evidence window approximately 06:20–06:25 UTC)

This section supersedes earlier operational snapshots in this document. Older PR heads, deployment SHAs, source counts, cron totals and production observations above remain historical only.

### Executive decision

- **Decision: NOT PRODUCTION READY.**
- **Evidence-based engineering completion: 35% (7 of 20 tracked workstreams have current implementation or test evidence).** This is a project-progress measure, not a production-readiness score. The remaining 13 workstreams are partial, blocked or not verified. No release gate is waived by this percentage.
- **Main SHA:** `977bf603ca23a3db6f5da5ac448f79ef05c1596d`.
- The repository, Supabase project and Vercel project are accessible through authorized connectors. Main has source-validation evidence, but scheduled health, release governance, staging, restore and end-to-end business workflows remain incomplete.
- No merge, production migration, production deployment, live email, application submission, purchase, subscription, paid staging resource, legal declaration or financial commitment was initiated during this refresh.

### Repository, governance and CI

- Repository: `velora-intelligence-org/velora-intelligence-site`; main remains at the SHA above. The live branch response reports `protected=false`. Required checks/review enforcement are therefore **not configured on main**; no settings were changed.
- Main push CI at the exact SHA includes successful source validation and deployment workflow evidence. This does not prove the current public site is healthy.
- The latest scheduled site-health run (`51905466876`, 2026-12-26) failed at the GitHub Pages check: the workflow requested `https://odorhenry002.github.io/velora-intelligence-site/` and received HTTP 404 for the root page after retries. The Vercel check and later provider-origin checks were skipped after this failure. PR #90 proposes the organization hostname, but its own source-contract job failed; PR #82 remains `action_required`. The organization Pages URL could not be independently fetched by the available web client and remains **NOT VERIFIED**.
- GitHub review queries found no submitted reviews for PRs #73, #78, #83, #88, #90, #91 or #92; PR #91/#92 review-thread queries were empty. Requested reviewers are not approvals. No current-head independent approval was evidenced for these release-impacting changes.
- Exact-head PR state at refresh:
  - **#92** — `fix/provider-confirmed-revenue-surfaces`, head `605cd5e2fd23cd78ef419024a27c42bc5b043709`, base `main`; all six jobs passed in run `51883945270`, including source validation, isolated PostgreSQL migration tests, Shopify OAuth E2E/Vault tests and provider-confirmed-revenue migration tests. No review recorded; no staging or production migration.
  - **#83** — head `c57fbae4b1f0180efb4238c2139c156dd1d7d6ab`, base `main`; source validation failed in run `51883981885`. Deno found four type errors: WebCrypto BufferSource typing in `paystack-webhook`, selected `store_products` relation typed as an array, and possibly-undefined currency fraction digits in the webhook and revenue-summary helper.
  - **#91** — head `ffca1170b0fa00cfd76576c7e2c6cef643683430`, base `main`; browser-worker and source-validation jobs passed, but PostgreSQL migration test failed in run `51880371303`. The rollback fixture opened a PL/pgSQL body with `AS $` but closed it with `$$`.
  - **#90** — head `c676ba293a4ee8aad6e34763b30b6b8547015b16`, base `main`; source validation failed in run `51880311503` on a stale Gmail-disconnect source assertion expecting `organization.owner_id` while the implementation uses the local alias `org.owner_id`. The other migration, Vault and OAuth jobs passed.
  - **#88** — head `4214a8d0cffbdf0ea4f56c17e88d1dea8399297e`; source validation runs recorded success. This does not activate the production preparer schedule.
  - **#85** — head `2f61d5427a10f89ec2a0b03455323407ed0537ee`; source validation runs recorded success. This is not proof that production suppression policy or live email sending is enabled.
  - **#73** — head `114f68abb80cc92997135f85ed064094a48891ff`; source validation passed. Independent review not recorded.
  - **#78** — report branch head before this refresh `8684ec95c0b1e8b14fc7a4223440f529eee81f8f`; source validation passed in run `51870594554`. No review recorded. This report update is being committed to the same reviewable PR branch; the new head still needs exact-head CI.
  - **#82** — head `de7fbf503e928fcb798e774c2a1bc12af1b3d920`; workflow result `action_required`, no jobs executed.
  - **#81** — head `6c8b32c1e1aeef483fe225270926f526ddcb8ebc`; no exact-head workflow run returned.
  - **#87** — head `ffa83cac70d562357600a8200ba3a3957e0afbd`; no exact-head workflow run returned.
- Three narrow follow-up PRs were created from the exact failing heads:
  - **#93** `fix/paystack-reconciliation-types`, head `ad5ec58e23100ffa32a9eb74beb60fb83cb508f6`, base `fix/paystack-reconciliation-hardening` (PR #83). It copies HMAC bytes into an ArrayBuffer, indexes the selected product relation as an array, and defaults optional currency fraction digits to 2. No exact-head CI run was returned because the PR targets a feature-branch base.
  - **#94** `fix/application-approval-fixture-delimiter`, head `28a89a91d17805a71161507efb4a8a95bd164b83`, base `security/action-request-owner-approval-rpc` (PR #91). It corrects the SQL fixture delimiter. No exact-head CI run was returned because the PR targets a feature-branch base.
  - **#95** `fix/source-rights-contract-alias`, initially head `cf7cc257d783941024583a8064c6af7b59515810`, base `fix/remote-feed-rights-gates-current` (PR #90). Its first push run failed because the test regex was over-escaped; a second commit `d6aae757a6a8496444cdc49e639fb496dacb7519` corrected the regex. After the report commit, corrected head `d6aae757a6a8496444cdc49e639fb496dacb7519` passed all five jobs in push run `51909007751` (source validation, PostgreSQL migration, Shopify OAuth E2E, Shopify migration and Vault runtime). No independent review is recorded.
- These child PRs remain open and unmerged. Their feature-branch base relationships are explicit dependencies; they are not production approvals. Do not merge a child independently of its parent.

### Production Supabase and migration evidence

- Project `gecptrxvdjwdtlktmmry` reports `ACTIVE_HEALTHY`, PostgreSQL 17.12, region `eu-west-1`. Production migration inventory is available through `20261225002058`.
- Supabase development-branch inventory is empty. There is no verified isolated staging branch/project in the connected workspace. No staging branch was created because compute can incur cost and no cost approval was supplied.
- Isolated GitHub Actions PostgreSQL 17 fixtures provide useful but limited evidence. PR #92's provider-confirmed-revenue migration test passed against an isolated database; PR #91's owner-approval fixture failed on the delimiter described above. These fixtures are not a production clone and do not establish equivalence of deployed Auth roles, RLS policies, Vault, secrets, extensions, cron or Edge Function configuration.
- No production migration was applied. The owner-approval changes in PR #91 and provider-confirmed-revenue changes in PR #92 remain proposed and require realistic staging replay, restore/rollback evidence, independent security review and separate migration approval.
- Backup/restore readiness is **NOT VERIFIED**. No backup-list/restore tool was available through the connected Supabase actions, and no restore rehearsal evidence was found.

### Security and integrity findings

- Supabase security advisor snapshot (2026-12-26 approximately 06:23 UTC):
  - 15 tables have RLS enabled with no policies. Several are in the private schema; this can be an intentional fail-closed design, but every table's exposure and service-role path must be confirmed.
  - 10 `SECURITY DEFINER` functions are executable by `authenticated`. The list includes worker claim/heartbeat/report RPCs and source-run/queue metrics functions. Review each function's owner/tenant checks, search path, grants and concurrency behavior; do not blanket-revoke without understanding callers.
  - Leaked-password protection is disabled.
- Performance advisor reports 41 unindexed foreign keys and 332 unused-index advisories. These are review/benchmark candidates, not authorization to add or drop indexes in production.
- The available audit did not complete a full penetration test or exhaustive code review for XSS, CSRF, SSRF, CORS, SQL injection, webhook replay, OAuth state, file uploads, admin routes or every tenant boundary. Those areas remain **NOT VERIFIED** until the dedicated test matrix is completed.
- All 72 deployed Edge Functions are reported ACTIVE. 32 have `verify_jwt=false`; each requires its intended alternate gate (HMAC/signature, owner/session check, scheduler secret or one-time OAuth state) to be verified at the HTTP/runtime boundary. A static inventory is not proof of safety.
- Google OAuth functions are deployed in the inventory; no secret values were read. Live token exchange, account identity, refresh rotation and revoke/reconnect were not exercised in this audit. Shopify OAuth's isolated callback/Vault/migration CI passed on PR #92, but a live merchant authorisation was not performed.

### Global opportunity and source coverage

- Production `sector_opportunities`: **62,295** rows; **5,189** have `source_verified=true`; **932** have `current_status_verification='verified_open'`; **61,283** are explicitly marked `unverified` for current status. Source verification and current-open status are separate facts and must not be conflated.
- Legacy `opportunities`: **261** rows; zero currently have `source_verification_status='verified'`; 260 are explicitly current-status unverified.
- Source registry: **93** rows, with country codes represented for **12** countries. Only **11** sources are both enabled, `open_data`, and `healthy`; **65** are `unreviewed`; 5 are restricted; 2 are manual-only; 3 open-data sources are degraded and disabled. This is a source registry, not verified global coverage. Opportunity records span 113 country codes, but that does not establish active, lawful or current ingestion in 113 countries.
- A global country/sector seed, source registry and active scheduled discovery jobs are implemented. Rights review, terms, permitted fields, credentials, rate limits, source freshness and record-level publisher status remain incomplete for much of the registry.

### Application workflow and submission evidence

- Production `job_applications`: **3,272** records — 2,997 `Queued`, 275 `Ready for review`. All 3,272 have `execution_state='not_queued'` in the current snapshot. These counts are records, not completed preparation or submission.
- `velora_submission_cases`: **1** record at `human_checkpoint`.
- Verified official portal adapters: **0 evidenced** in this audit. Confirmed portal submissions/receipts: **0 evidenced**. Do not infer submission from a queued row, prepared CV, browser handoff or status label.
- Cron job `velora-application-preparer-5m` is inactive. The preparer function can be deployed while its scheduled trigger is disabled. The task worker/requeue schedules are active, but the live queue snapshot above does not show executable application tasks.
- The aspiration of 20 applications/minute has not been benchmarked. No safe per-provider capacity can be claimed until mock/sandbox tests measure throughput, rate limits, human steps, retries, concurrency and confirmed receipts.

### Outbound email, payments and revenue

- Cron job `velora-email-auto-sender-5m` is inactive. No live email was sent during this audit. Reply monitoring and stale-send reconciliation schedules exist, but those do not prove delivery. Suppression/unsubscribe/bounce/complaint enforcement still needs production-schema and realistic staging verification before activation.
- Production `store_orders`: **10 pending**, total **NGN 250,000** (25,000,000 kobo); **0 paid**. `global_revenue_ledger` has **0 verified receipt rows**; invoice payment allocations **0**. Confirmed revenue evidenced by these tables: **NGN 0**. Pending checkout value is not revenue.
- Paystack initialize/verify/webhook and store-admin functions are deployed in the inventory, but live settlement and webhook delivery were not exercised. PR #83 fixes the owner-reconciliation receipt path and currently has a Deno type-check failure; PR #93 is its type-fix follow-up. PR #92's provider-confirmed-revenue migration/UI tests passed isolated CI but are not deployed.
- No Shopify live merchant authorisation or live order sync was performed. No payment, customer communication or fulfilment action was taken.

### Deployment and operational health

- Vercel project `velora-intelligence-site-org` has a verified default domain `velora-intelligence-site-org.vercel.app`. One production-target deployment is READY: `dpl_32VcX5dmNnWETSnzpkAWJLhBtvjB`, commit `cf43471e295fd7b19aa8edf90bc7d5f4e5290d49`, branch `security/provider-confirmed-revenue-only`. GitHub comparison reports main is one commit ahead of that deployed SHA (no file diff returned). This is not proof that the currently reviewed main SHA is deployed.
- Latest preview deployment observed: `dpl_7z6jQcbhcmeLXgmFvW6EPUuDaeSL`, commit `bc0fab206f4d39f2567d3ba77f1324461cb81302`, branch `fix/provider-confirmed-revenue-surfaces`, state READY, target null (preview). Project SSO protection is enabled; anonymous public access and authenticated user journeys were not verified. Vercel runtime-error query returned no matching error logs in a 50-minute window; this is not an uptime test.
- Supabase cron inventory: **27** jobs, **24 active**, **3 inactive** (email auto-sender, application preparer and CanadaBuys official reconciliation). In the last 24 hours, `cron.job_run_details` reported **3,038 succeeded** and **625 failed** (3,663 total; approximately 17.1% failed). Failures are distributed across multiple discovery, processing, email-monitoring and queue jobs; root causes require per-job log/compute correlation. Do not tune schedules or resource limits without staging measurements and approval.
- Monitoring is partial: CI scheduled checks are failing; Supabase logs are queryable; Vercel runtime error query returned no records in the sampled window. Alert delivery, on-call ownership, restore drill and incident runbook execution remain **NOT VERIFIED**.

### Capability status register

| Capability | Current status | Evidence / limitation |
|---|---|---|
| Repository baseline | TESTED | Main SHA and PR inventory read live |
| Main source validation | TESTED | Exact-main validation pass; does not prove production |
| Supabase database | LIVE VERIFIED | Project reports ACTIVE_HEALTHY; no restore proof |
| Production migration inventory | IMPLEMENTED | Recorded through 20261225002058; no staging diff |
| Edge Functions | PRODUCTION DEPLOYED | 72 ACTIVE; 32 JWT-disabled routes need runtime gate tests |
| Scheduled discovery | PRODUCTION DEPLOYED | 24/27 cron jobs active; 625 failures in 24h |
| Source registry | IMPLEMENTED | 93 entries; 11 enabled healthy open-data sources |
| Current opportunity status | BLOCKED | 61,283 sector records explicitly current-status unverified |
| Application preparation | BLOCKED | Preparer cron inactive; all 3,272 app records not_queued |
| Official portal submission | NOT VERIFIED | 0 verified adapters/receipts evidenced |
| Outbound email | BLOCKED | Sender cron inactive; production suppression path not fully verified |
| Paystack reconciliation | BLOCKED | 10 pending, 0 paid, 0 verified receipt rows; PR #83 type errors |
| Shopify OAuth | TESTED | Isolated CI passes; no live merchant authorisation |
| Vercel production | PRODUCTION DEPLOYED | READY deployment is not exact main SHA; SSO/public path not tested |
| GitHub Pages health | BLOCKED | Scheduled check returns HTTP 404 on stale hostname |
| Security/RLS review | BLOCKED | 10 SECURITY DEFINER warnings; 15 RLS/no-policy findings; full audit incomplete |
| Staging equivalence | NOT IMPLEMENTED | No staging branch/project verified |
| Backup/restore/rollback | NOT VERIFIED | No restore rehearsal or rollback evidence |
| Performance benchmark | NOT IMPLEMENTED | 20/min target unmeasured; cron failures ~17.1% |
| Monitoring/incident readiness | BLOCKED | Health check failures; alert/runbook proof incomplete |

### Prioritized blocker register and acceptance criteria

| Severity | Root cause / blocker | Required fix and verification | Owner / dependency | Approval |
|---|---|---|---|---|
| CRITICAL | Main branch protection is disabled | Configure required exact-head CI, independent review and stale-approval dismissal; verify settings/API and test a protected PR | Repository owner | Explicit settings approval |
| CRITICAL | No realistic staging or restore evidence | Obtain a cost-approved isolated environment; reproduce production roles/RLS/Vault/extensions; restore a backup; replay full migration chain and rollback | Database/release owner | Explicit staging cost and migration approval |
| CRITICAL | SECURITY DEFINER and RLS findings not fully adjudicated | Review all 10 functions and 15 no-policy tables; test owner/member/outsider, direct grants, service-role and cross-tenant access; fix narrowly | Security lead | Separate production migration approval |
| CRITICAL | Production Pages health is failing; Vercel access path is gated/unverified | Correct the authoritative Pages host; exact-head CI; verify anonymous and authenticated routes on approved preview; record response codes and logs | Release engineer | Preview/deployment approval |
| HIGH | PR #83 Paystack type errors; #93 follow-up lacks CI | Run Deno check and webhook/revenue contract tests on a parent-branch exact head; prove idempotency, currency minor units and server-to-server receipt evidence | Commerce engineer | Independent review; no live payment |
| HIGH | PR #91 approval fixture failure; #94 follow-up lacks CI | Correct delimiter, rerun PostgreSQL 17 migration, direct-update denial, owner/member/outsider, rollback and concurrency tests | Security/database engineer | Independent review and migration approval |
| HIGH | PR #90 source-contract failure; #95 corrected head lacks CI | Rerun exact-head source validation; confirm regex tests the actual `org.owner_id` guard and does not weaken authorization | Security engineer | Independent review |
| HIGH | 61,283 current-status-unverified opportunities and 65 unreviewed sources | Complete publisher identity/status, terms, rights, permitted-field, rate-limit and freshness review; use conservative tri-state status and source evidence | Source operations lead | Provider terms/account authorization |
| HIGH | No verified submission adapters/receipts; application preparer schedule inactive | Verify one official provider at a time in mocks/sandbox; record rate limits and human steps; require owner approval for declarations/final submit; prove receipt audit | Applications lead | Specific live-route approval after staging |
| HIGH | 625 cron failures/24h | Correlate each failed job with Edge Function logs, compute, statement timeout and retries; benchmark a staging replay; require sustained success target before release | Operations/database lead | Approval for production tuning |
| HIGH | No verified paid revenue | Test Paystack with provider sandbox, signed webhook and reconciliation fixture; production requires separate live payment approval | Commerce/finance owner | Explicit financial approval |
| MEDIUM | 41 unindexed FKs and 332 unused-index advisories | Use staging EXPLAIN ANALYZE/BUFFERS and write-amplification benchmarks; propose only measured index changes | Database performance owner | Migration approval |
| MEDIUM | Leaked-password protection disabled | Review auth impact, enable in a controlled change, test recovery and sign-in policy | Auth owner | Explicit Auth configuration approval |
| MEDIUM | 20 applications/minute target unmeasured | Benchmark discovery, dedupe, preparation, provider queue and submission separately; enforce per-provider quota and human gates | Performance/integrations lead | No live submissions during test |

### Release milestones

1. **Governance and security gate:** protect main; complete exact-head CI and independent reviews for PRs #83/#93, #91/#94, #90/#95 and the remaining release-critical PRs. Acceptance: no failing required checks, no unresolved critical security finding, no stale approval.
2. **Staging and recovery gate:** obtain explicit cost approval; build a production-equivalent isolated database; restore a backup; replay all candidate migrations; test RLS, grants, Vault, OAuth, webhook idempotency, queue concurrency and rollback. Acceptance: reproducible restore and rollback evidence attached to the PR.
3. **Workflow gate:** validate source rights and current status; prove one record from discovery through preparation and a mock official-route submission; verify a provider receipt only in sandbox. Acceptance: zero unverified records presented as current, zero unauthorized external calls, and an auditable receipt trail.
4. **Operational gate:** resolve Pages/Vercel access, reduce cron failure rate below an agreed threshold over a continuous 24-hour staging run, add alert delivery and rehearse incident recovery. Acceptance: exact SHA, route smoke tests, dashboards and runbook sign-off.
5. **Controlled release gate:** request separate approvals for each merge, migration and production deployment. Keep email and application submission disabled until all provider-specific permissions and safety gates pass. Benchmark 20/minute only in staging and publish measured capacity, not an aspiration as an achieved result.

### Explicit outstanding approvals

- Main branch-protection/ruleset changes.
- Any Supabase staging compute or paid resource.
- Backup restore or production backup configuration changes.
- Any production database migration or RLS/grant/Auth setting change.
- Any PR merge, including the parent/follow-up PRs listed above.
- Any preview deployment or production deployment/promotion.
- Any live email, application, customer contact, purchase, payment, subscription or legal/financial action.

**Final disposition:** Keep Velora in controlled development/operations mode. Do not declare it production ready, do not activate automatic email or application submission, and do not claim 20 applications/minute or global coverage until the above acceptance evidence exists.


### Post-refresh CI update — 2026-12-26

- PR #95 corrected head `d6aae757a6a8496444cdc49e639fb496dacb7519` passed all five jobs in exact-head push run `51909007751`. This verifies the source-contract alias assertion and the workflow's PostgreSQL/Shopify fixture jobs; it does not constitute an independent security review or production deployment.
- The refreshed report in PR #78 is now at head `21eb4152092e8dc0c59f1b47e585a21435f7dfd0`. Its exact-head source-validation run `51909129719` was queued at the last check; treat report CI as **PENDING** until completion.
- PRs #93 and #94 still have no exact-head workflow run because their base branches are feature branches and the relevant pull-request workflow is scoped to `main`. Their code changes remain **NOT VERIFIED** by CI.


### Complete pull-request inventory at 2026-12-26 06:27 UTC

The repository search returned **27 open PRs**. The exact-head table above covers the PRs that directly affect the current release blockers and the three follow-ups. The remaining open PRs are listed here so they are not lost or mistaken for merged work:

| PR | Title | State |
|---|---|---|
| #7 | Add Windows Playwright desktop agent | Open |
| #15 | test: fix workspace owner assertion contract checks | Open |
| #16 | docs: define Phase B–D global revenue operations build plan | Open |
| #56 | Gate remote-work feeds by source rights registry | Open |
| #61 | Milestone 5: harden truthful opportunity preparation | Open draft |
| #64 | Document evidence-based opportunity current-status verifier contract | Open draft |
| #65 | Preserve CanadaBuys tri-state status and existing deadlines | Open draft |
| #66 | Integrate truthful preparation provider hardening on current main | Open draft |
| #67 | Restore World Bank source permission gate | Open draft |
| #71 | Fail closed on outbound email pause by default | Open draft |
| #72 | Add isolated read-only Grants.gov status verifier | Open draft |
| #73 | Preserve inconclusive CanadaBuys status and deadlines | Open draft |
| #75 | Add read-only Grants.gov status verifier core | Open draft |
| #76 | Build bounded read-only Grants.gov API adapter and one-record canary | Open draft |
| #78 | Velora finalisation and readiness report | Open |
| #81 | Remove TypeScript syntax from outbound pause helper | Open |
| #82 | Use organization GitHub Pages URL in health checks | Open |
| #83 | Harden Paystack reconciliation and add revenue operations snapshot | Open draft |
| #85 | Complete outbound email no-send route regression coverage | Open draft |
| #87 | Add bounded read-only Grants.gov status verification | Open draft |
| #88 | Harden truthful application draft provider and persistence | Open draft |
| #90 | Enforce registry rights before scheduled source ingestion | Open draft |
| #91 | Enforce owner approval and atomic audit for application execution | Open draft |
| #92 | Enforce provider-confirmed receipts across revenue surfaces | Open |
| #93 | Fix Paystack revenue reconciliation type-check errors | Open |
| #94 | Fix application approval rollback fixture SQL delimiter | Open |
| #95 | Fix source contract for aliased Gmail disconnect owner check | Open |

Recent closed PRs relevant to reconciliation are **#84** (provider-confirmed receipts predecessor), **#89** (owner approval predecessor), **#86** (source-rights predecessor), **#77** (owner-approval predecessor), **#79** (CanadaBuys date parser), **#80** (approval test fixture), **#59/#58/#57/#68/#70** (outbound-email predecessors/reconciliations), **#63/#62** (CanadaBuys/outbound follow-ups), and **#60** (Shopify OAuth/Vault). The search endpoint reports these as closed; except where a merge SHA is explicitly verified in PR detail, closure is not treated as proof of merge. Do not reopen, merge, or delete branches solely from this inventory.

### PR dependency graph and review disposition

- **Revenue/payment:** #83 (Paystack reconciliation) → #93 (type-fix follow-up); #92 is the provider-confirmed-revenue migration/UI candidate. #84 is a closed predecessor. Keep #93 based on #83 and #92 separately reviewed; neither is production authority.
- **Application approval:** #91 (atomic owner approval) → #94 (SQL fixture delimiter fix). #89 and #77 are closed predecessors; #80 is a closed test-fixture follow-up. No production migration has been applied.
- **Source rights and Pages health:** #90 (rights gates and organization Pages health) → #95 (source-contract assertion fix). #86 is a closed predecessor; #82 separately proposes the Pages URL correction. PR #95 exact-head CI passed run 51909007751 after its second commit; #90's parent head remains failed until the follow-up is incorporated/reconciled.
- **Outbound safety:** #71 is the fail-closed pause follow-up; #81 is based on the outbound reconciliation branch; #85 contains no-send regression coverage. #57/#58/#59/#68/#70 are closed predecessors/reconciliations. Do not treat a closed predecessor as production enablement; the production email sender cron is inactive.
- **Grants.gov:** #75 (pure verifier core) → #76 (bounded API adapter); #72 and #87 are related read-only verifier work. Keep the adapter read-only and canary-bounded; no live API canary or persistence permission is implied.
- **CanadaBuys:** #65 depends on the outbound branch; #73 is the main-based replay. #79 is closed. Preserve ambiguous/malformed status as unverified.
- **Preparation:** #61 is the older provider-hardening work; #66 is its current-main integration attempt; #88 is the truthful-draft persistence hardening. No production preparer schedule activation is authorized.
- **Reporting:** #78 is the report branch, base main, latest recorded report head 2eaab14a7ecd08be73716a4e4a8d03bc4b061ba1 before this inventory append. Its earlier exact-head workflow was queued on a prior report revision; no exact-head CI result for the final inventory append is asserted here.

No independent review was recorded on the checked release-impacting PRs #73, #78, #83, #88, #90, #91 and #92. The #91/#92 review-thread queries returned no threads. Branch protection is disabled on main, so required review/check enforcement is not currently effective. Request a fresh independent review against each final head after CI completes.


---

## Execution continuation — 2026-12-26 (latest connector refresh)

### Exact-head CI and PR state changes

- **PR #78 report:** exact report head `efc6b6924770641f6f95e38a9b8fdd06d9d4d1b9` completed all five jobs successfully in run `51909214983`: source validation, PostgreSQL migration, Shopify OAuth E2E, Shopify Vault runtime and Shopify migration. The report PR remains open and unmerged.
- **PR #90 source-rights:** latest head `a1f3831137c5cf47c46ca92632aba3ecb65d1c95`; exact-head source validation passed in run `51910183518`. No review recorded.
- **PR #91 owner approval:** latest head `d961ef4d083f91ee240cb9304df4090202220d42`; source validation and browser-worker validation passed in runs `51910361941` and `51910361946`. The current parent branch already contains the corrected SQL fixture delimiter. No review recorded.
- **PR #94** (SQL fixture child) and **PR #95** (source-contract child) are now **CLOSED, UNMERGED**. Their review lists are empty. They were not reopened. Their corrections are present in the current parent feature branches: PR #91's fixture uses a matching `$$` delimiter, and PR #90's test asserts the actual `org.owner_id` alias. Parent CI now passes for the checked jobs.
- **PR #83 Paystack:** the type corrections from child PR #93 were incorporated directly into the existing parent feature branch, avoiding a separate merge. New exact head: `a752ed9166283bb30e46d250efbb1a0b1c1eb00d`. A five-job PR workflow started as run `51910790368`; it was still **IN_PROGRESS** at this refresh. Do not treat it as passed until every job completes successfully. PR #93 remains open, based on the parent feature branch, and unmerged.
- **PR #92 provider-confirmed revenue:** remains open at head `605cd5e2fd23cd78ef419024a27c42bc5b043709`; the six previously recorded CI jobs passed. No review recorded and no production migration.
- Reviews queried for PRs #83, #90, #91 and #92 returned no submitted reviews. Green CI does not satisfy the independent review gate.

### Vercel refresh

- Vercel's current GitHub status context for the Paystack branch reports **failure** with a build-rate-limit URL (`upgradeToPro=build-rate-limit`). This is a provider build-quota/plan restriction signal; no upgrade was attempted.
- The connected Vercel project reports `live=false` and SSO protection enabled. Its latest production-target deployment remains READY at `cf43471e295fd7b19aa8edf90bc7d5f4e5290d49`; the project also has a later READY deployment with target null (preview). The preview is not evidence of a production release.
- Do not change project protection, purchase an upgrade, or promote a deployment without explicit approval. The production public/authenticated route remains unverified.

### Work performed in this continuation

- Incorporated the Paystack type fixes into PR #83's existing feature branch only. The changes retain the existing provider verification, HMAC comparison, order-state update, fulfilment upsert and idempotent revenue receipt logic; no live payment was processed.
- Confirmed the current parent branches for PRs #90 and #91 contain their respective previously failing test fixes and their latest checked workflows pass.
- No main-branch commit, PR merge, production deployment, production migration, credential read, live email, application submission or financial action was performed.

### Current next gates

1. Wait for all five jobs on PR #83 head `a752ed9166283bb30e46d250efbb1a0b1c1eb00d`; if any fail, inspect logs and fix the root cause on the same feature branch.
2. Resolve Vercel build-rate-limit through existing quota availability or an explicitly approved plan decision; do not bypass it.
3. Obtain independent reviews on PRs #78, #83, #90, #91 and #92 against their final exact heads.
4. Keep all PRs open pending explicit merge approval; do not activate production cron schedules, migrations or deployment.


## Authoritative continuation refresh — 2026-12-26 (latest verification)

This section supersedes earlier PR #83/#93 status and the prior report-head CI status above.

### Exact-head verification completed

- **Integrated PR #98** remains OPEN, DRAFT, unmerged, at exact head `9a6a7055de660e19a8f962702b41e2d7316246f2`. Workflow run `51910774688` completed successfully with all six jobs: source validation, provider-confirmed revenue PostgreSQL migration test, general PostgreSQL migration test, Shopify OAuth E2E, Shopify Vault runtime and Shopify migration. The checks include isolated database fixtures; they do not prove a production migration, live Paystack transaction, merchant connection, or functional preview.
- **PR #83** is now CLOSED, UNMERGED, superseded by PR #98. Its latest Paystack type-fix workflow `51910790368` also completed all five jobs successfully, but the parent PR was closed as part of consolidation. Do not reopen or merge it.
- **PR #93** is now CLOSED, UNMERGED, superseded by PR #98. Its type corrections are included in the integrated candidate. No separate follow-up merge is needed.
- **Readiness report PR #78** current head before this append was `9fff6b09c3054c162cf440400ca9ddb5dee4f004`. Exact-head workflow `51911371132` completed all five jobs successfully: source validation, PostgreSQL migration, Shopify OAuth E2E, Shopify Vault runtime and Shopify migration. This append changes the report head; exact-head validation must be checked again after the update.
- **PR #98 independent review**: review query returned no submitted reviews. The PR remains draft and mergeable; mergeability is not approval.

### Hosting limitation

- PR #98 still has no Vercel preview deployment for its exact head. The Vercel status context reports the Hobby build-rate limit. No paid upgrade or workaround was attempted.
- The organisation Vercel project's SSO protection and the custom-domain/repository mismatch described above remain unresolved. No public or authenticated functional test is claimed.

### Current disposition

- PR #98 is the single integrated Paystack/revenue-operations candidate. Keep it draft until an independent security review, production-equivalent migration/restore rehearsal, and an accessible preview with functional tests are complete.
- PR #78 remains an open documentation PR; its prior exact-head CI passed, and this appended revision requires its own exact-head result.
- Production decision remains **NOT PRODUCTION READY**. No PR merge, production migration, production deployment, live payment, email, application submission, purchase or financial/legal action was performed.


## Production-schema compatibility and security review — 2026-12-26

### PR #98 compatibility review

- Reviewed the integrated candidate migration `20261226170000_require_provider_confirmed_revenue_receipts.sql` against the live PostgreSQL 17 schema. The migration version is **not present** in production migration history; no production DDL or data change was applied.
- Live schema confirms `public.global_revenue_ledger` and `public.invoice_payment_allocations` exist, both have RLS enabled, and the unique index `global_revenue_ledger_org_store_order_key` supports the candidate's `ON CONFLICT (organization_id, store_order_id)` receipt upsert.
- Existing live triggers are `guard_global_revenue_verification`, `guard_allocated_ledger_changes`, `validate_invoice_payment_allocation` and `validate_revenue_ledger_client`. The live definitions are the older owner-verification/receipt-allocation versions; the candidate replaces the first and third and adds stricter provider evidence/immutability. Production currently has zero revenue-ledger rows, so the candidate legacy-row demotion has no current rows to alter, but must still be rehearsed against a realistic snapshot before release.
- The live `VELORA INTELLIGENCE` organization name currently resolves to exactly one row, with ID `fe577b61-ce5a-4a47-9663-32cf9a19b2d7`; dynamic lookup in the candidate webhook is therefore compatible with the current production data and removes the stale hardcoded tenant reference.
- The live `global_revenue_ledger` unique index and existing trigger names align with the candidate migration. The candidate is still **not production-verified**: disposable PostgreSQL 17 CI is not a production clone, and no staging restore/replay was run.
- The Paystack webhook updates the order, queues fulfilment, then writes the revenue ledger. If the ledger write fails, it returns HTTP 500 so Paystack can retry; the upsert is idempotent. This is recoverable by retry but is not a single database transaction across order, fulfilment and ledger writes. Preserve retry/reconciliation monitoring and verify crash/failure recovery in staging.
- The owner reconciliation handler also updates order/fulfilment before ledger insertion; it returns an error if ledger insertion fails and permits a retry while the order remains paid. Verify this retry path with injected failures before release.
- Currency conversion uses the currency's minor-unit fraction digits; the current setup document says the store initially accepts NGN only. Keep currency allowlisting explicit if additional currencies are later enabled.

### CORS correction on the integrated branch

- The live Vercel organisation project is `velora-intelligence-site-org`; its canonical domain is `https://velora-intelligence-site-org.vercel.app`. The earlier PR #98 allowlist included `https://velora-intelligence-site.vercel.app`, which belongs to the legacy project linked to the personal repository, and omitted the organisation project's canonical domain.
- Corrected the PR #98 feature branch to add the canonical organisation domain while retaining the legacy origin for compatibility. Added an explicit regression assertion to `tools/test-store-admin-ops-cors.mjs`.
- Updated PR #98 head is now `d0c0bc65d0f408d1f8982cb8b36f7977f42a7d83`. Exact-head workflow `51911743879` was still running at this report update; source validation had already passed the new CORS test and other source checks, while PostgreSQL and Shopify jobs remained in progress. Do not claim full CI success until all six jobs finish.

### Private-schema RLS finding — qualified access review

- Supabase's all-schema inventory and security advisor identify two project-owned tables with RLS disabled: `private.uk_procurement_fetch_queue` (907 rows) and `private.velora_platform_token_vault` (0 rows).
- The private schema has USAGE granted to authenticated users, but read-only `has_table_privilege` checks returned **false** for anon, authenticated and service_role for SELECT/INSERT (and service_role UPDATE) on both tables; `information_schema.role_table_grants` showed only the postgres owner grants. No RLS policies exist on either table.
- Therefore, the advisor's generic "fully exposed" wording is **not independently confirmed as direct table access** in the current privilege snapshot. The missing RLS remains a critical defense-in-depth finding, especially for the token vault. Several token-vault routines are SECURITY DEFINER, owned by postgres, and EXECUTE is granted only to service_role/postgres; their bodies and caller authorization still require independent review. The two UK queue routines are SECURITY INVOKER with PUBLIC EXECUTE but direct table privileges are absent for API roles; verify actual API schema exposure and worker call path before changing grants.
- Do not blindly enable RLS or add broad policies. The advisor's suggested SQL is:
  `ALTER TABLE private.uk_procurement_fetch_queue ENABLE ROW LEVEL SECURITY;`
  `ALTER TABLE private.velora_platform_token_vault ENABLE ROW LEVEL SECURITY;`
  This SQL has **not** been executed. First document trusted worker ownership, function execution identity, API-exposed schemas and required service access; then propose narrowly scoped policies/grants and test them in staging.

### Current disposition

- PR #98 remains open/draft. No independent review, staging clone/restore rehearsal or accessible Vercel functional preview is evidenced.
- The current integrated branch contains the canonical Vercel CORS origin correction; exact-head CI is pending.
- The private-schema RLS finding is open for a separately reviewed security change. No production changes, secrets access, payment, email, application submission, merge or deployment occurred.
- Production decision remains **NOT PRODUCTION READY**.


## Follow-up verification — 2026-12-26 (latest PR #98 CI and private-schema access)

### PR #98 exact-head CI completion

- Integrated PR #98 exact head `d0c0bc65d0f408d1f8982cb8b36f7977f42a7d83`, workflow run `51911743879`, completed **all six jobs successfully**: provider-revenue migration test, source validation, Shopify Vault runtime, Shopify migration, Shopify OAuth end-to-end, and general PostgreSQL migration test.
- Source validation included the CORS allowlist regression for the canonical organisation Vercel domain, as well as type checks and the existing application, email, payment, source-rights and revenue-contract test suites.
- This is isolated CI evidence only. PR #98 remains open/draft/unmerged; no live Paystack transaction, production migration, production deployment or merchant OAuth connection was performed.

### Effective private-schema access and token-vault routines

- Read-only PostgreSQL privilege checks show `private` schema USAGE is granted to `authenticated` and `service_role`, but not `anon`. The `vault` schema is not usable by anon/authenticated; service_role has USAGE. No anon/authenticated/service_role direct SELECT/INSERT privileges were found on either `private.uk_procurement_fetch_queue` or `private.velora_platform_token_vault`; the tables have no RLS policies and RLS remains disabled.
- The two private UK queue routines have default function EXECUTE (effective for anon/authenticated/service_role), but are SECURITY INVOKER. Authenticated can resolve the private schema, while the direct table privileges required by these routines are absent. Thus the checked API roles cannot use these routines to read/write the queue tables under their own privileges. The live scheduled jobs invoke both routines as database role `postgres`; this is the evidenced worker execution path.
- The four public token-vault SECURITY DEFINER routines (`velora_mark_platform_connection`, `velora_read_platform_oauth_tokens`, `velora_revoke_platform_oauth_tokens`, `velora_store_platform_oauth_tokens`) have effective EXECUTE for `service_role` and `postgres` only; anon and authenticated EXECUTE checks are false. Their function search paths are pinned to known schemas. The store routine additionally checks workspace owner/admin membership against the supplied user ID. The read, mark and revoke routines do not perform their own workspace-membership checks; this is acceptable only while their service-role-only execution boundary is preserved and callers enforce authorization before invoking them.
- The SQL setting `pgrst.db_schemas` was not readable from the current database session, so the exact PostgREST exposed-schema list remains **NOT VERIFIED**. Do not infer that `private` is or is not exposed from that NULL result. Even if exposed, current direct table grants and invoker-function behavior do not establish direct table access for the checked API roles; verify the dashboard/API configuration and server-side callers before making a final exposure determination.
- Security disposition: no confirmed direct token-vault table read by anon/authenticated in the checked privilege snapshot, and no anon/authenticated EXECUTE on the SECURITY DEFINER token routines. The remaining risk is defense-in-depth (RLS disabled), plus reliance on server-side service-role caller authorization for read/mark/revoke. Do not enable RLS or broaden grants blindly; stage narrowly scoped changes after mapping the actual callers and API schema configuration.

### Updated release gate

- PR #98 has a complete green exact-head CI run, but still lacks independent security review, production-equivalent Supabase restore/migration rehearsal, accessible Vercel preview and end-to-end functional verification.
- PR #78 report PR remains open and unmerged. This new report revision requires its own exact-head CI result.
- Production decision remains **NOT PRODUCTION READY**. No production data/schema/function/cron change, merge, deployment, external email, application submission, purchase or financial action was performed.


## Deployed platform-connection function review — 2026-12-26

- Read-only inspection of the deployed Supabase Edge Function `velora-platform-connection` (ACTIVE, version 2, `verify_jwt=false`) found that POST requests manually validate the bearer token with `auth.getUser`, then require workspace owner/admin membership before the `start`, `test` or `revoke` actions. OAuth callback GET requests use a hashed, expiring, one-time state record and PKCE verifier; token exchange and identity verification occur server-side before calling the service-role-only token storage RPC. No token values were printed or retrieved from the database.
- This caller authorization provides the missing outer boundary for the service-role-only read/mark/revoke RPCs: the deployed POST handler checks the signed-in user and workspace before invoking them. Preserve this check on every future call path. The OAuth callback is intentionally unauthenticated at the browser session layer but is bound to the one-time state, PKCE verifier and pending workspace/user record.
- The deployed function's CORS allowlist contains GitHub Pages, Netlify and the legacy personal-project Vercel domain, but omits the organisation project's canonical `https://velora-intelligence-site-org.vercel.app` origin. Its fallback response origin is GitHub Pages, so browser calls from the organisation Vercel domain will not receive a matching allow-origin header. This is a concrete deployed CORS compatibility gap.
- The deployed function's source is not present at the expected repository path `supabase/functions/velora-platform-connection/index.ts` on main; GitHub code search found only the UI caller in `platform-connections.html`. This is source-of-truth drift: do not hot-edit the deployed function or invent a repository file. Restore the exact deployed source into the existing repository, review it, add the organisation origin and a CORS regression test on a feature branch, then deploy only after independent review and explicit deployment approval.
- The Edge Function has `verify_jwt=false`, but POST actions do perform explicit user verification. Keep the manual authentication mandatory; do not infer that `verify_jwt=false` alone makes the endpoint unauthenticated. The OAuth callback GET route must retain one-time state/PKCE protections and must not expose tokens.
- No production function change was made. This finding adds a further reason the current platform connection UI cannot be declared end-to-end production verified.


## Platform connection source restoration candidate — 2026-12-26

- Restored the currently deployed Supabase Edge Function `velora-platform-connection` (ACTIVE version 2, `verify_jwt=false`) into the existing repository at `supabase/functions/velora-platform-connection/index.ts` on feature branch `fix/platform-connection-source-and-cors`. Source was retrieved from the deployed function; no token values or secrets were retrieved.
- The only runtime logic change is adding the organisation Vercel canonical origin `https://velora-intelligence-site-org.vercel.app` to the existing allowlist. Existing allowed origins are retained. Authentication, workspace owner/admin authorization, OAuth one-time state, PKCE, server-side token exchange, token storage RPC, connection test and revoke paths are preserved.
- Added source-contract assertions to `tools/test-source-contracts.mjs` for canonical CORS, authenticated POST, workspace authorization, state/PKCE and token read/revoke RPC paths.
- Opened draft PR #100: https://github.com/velora-intelligence-org/velora-intelligence-site/pull/100. Head commit `054b9b74070ae123b1df7016e2e44b0a2f1dcb2a`; base main was `c283aa669dc6b04ab4d01eca79ad24eb251e9927`. At initial exact-head workflow lookup, no workflow run had yet been returned; exact-head CI is therefore **PENDING / NOT YET OBSERVED**, not passed.
- PR #100 is source restoration and a candidate CORS correction only. No Supabase Edge Function deployment, configuration/secret change, production data mutation, OAuth authorization, merge or external action occurred. Require independent review, exact-head CI, preview/browser verification and explicit deployment approval before release.
- The readiness report's own exact-head workflow `51912228903` completed all five jobs successfully on report commit `1f5adb6119aa42c1d2deb845503e1baa19868af5`.


### PR #100 validation follow-up

- PR #100 current head is `9b1ca4554d860a9baa9dc772897b6284299aa464` (three commits, two files). The first workflow on the initial head `054b9b74070ae123b1df7016e2e44b0a2f1dcb2a`, run `51913144190`, failed in the new source-contract test because the added regular-expression literal was incorrectly escaped. The production Edge Function type-check and earlier security helper tests in that run passed; the failure was isolated to the newly added test source.
- Corrected the test regexes in the latest commit. Exact-head rerun `51913185968` is in progress; the validator syntax step has passed and production Edge Function type-check is running. Do not describe PR #100 CI as green until all jobs complete successfully on this exact head.
- The original deployed Edge Function source is now tracked in the feature branch; the canonical organisation Vercel CORS origin is added. This is not deployed.


## Latest continuation verification — 2026-12-26

- PR #100 latest observed head is `c87388579da8123e5c5732791de30c58864bb69f` (7 commits; 2 files changed; +177/0). Exact-head workflow `51915143167` completed all five jobs successfully: source validation and production Edge Function type-check, Shopify Vault runtime, Shopify OAuth end-to-end against isolated Postgres/PostgREST/Vault, Shopify migration rollback/concurrency, and general PostgreSQL migration tests. The earlier head `9b1ca4554d860a9baa9dc772897b6284299aa464` also passed five jobs in run `51913185968`; its first test attempt failed due to a malformed test regex, which was corrected before the successful rerun.
- PR #100 remains OPEN, DRAFT, unmerged and mergeable. The review query returned no submitted reviews. The patch restores the deployed `velora-platform-connection` source and adds the organisation Vercel origin while retaining the existing origin allowlist. This is not a deployed fix; no Supabase function deployment, OAuth action, production migration, merge or domain change occurred.
- The report PR #78 is also open and unmerged. Its latest observed head is `5390f27f7aeb45c156a96af81be1f6868682889e`; exact-head workflow `51915396341` was in progress at this refresh. A previous report revision passed five jobs, but that does not certify this latest head.
- Release decision remains **NOT PRODUCTION READY**. Independent security review, production-equivalent staging/restore and rollback rehearsal, accessible preview and real user-journey verification remain outstanding. No production or external action was performed.
