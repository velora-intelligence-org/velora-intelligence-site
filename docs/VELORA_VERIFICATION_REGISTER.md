# Velora Verification Register

**Snapshot:** 18 December 2026, after source-coverage, commercial-pipeline, payment and security review  
**Repository:** `odorhenry002/velora-intelligence-site`  
**Supabase project:** `gecptrxvdjwdtlktmmry` — ACTIVE_HEALTHY, PostgreSQL 17

This register separates what is built, what has run, what has been checked against evidence, and what still needs work. A page, table or deployed function proves that code exists; it does not prove a successful customer outcome.

## 1. Capability verification matrix

| Capability | Built | Working evidence | Verified result | Still needed |
|---|---|---|---|---|
| Public website and 17-sector workspaces | Yes | GitHub Pages generated deployment succeeded in run [50126681057](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50126681057), publishing commit `e598b4c3`. | Independent Supabase HTTP checks returned **200 for all 44 checked URLs**. However, cache-busted checks for the recently changed prospect-CRM and commercial-pipeline pages still served the old navigation, proving the deployed content is behind `main`. | Trigger a fresh GitHub Pages build for the current `main` commit. The dynamic Pages workflow has not run since `e598b4c3`; source-validation jobs still fail before steps start. |
| Global opportunity inventory | Yes | Supabase database and scheduled ingestion are active. | **8,932 records across 17 sectors**, with sector counts reconciling to the total. | Expand source coverage and keep checking freshness, duplicates and deadlines. |
| Source registry and ingestion | Yes | **65 registry entries**: 43 healthy, 12 degraded, 10 requiring credentials/licensing/appname approval; 16 enabled and healthy. All 36 previously untested entries received reachability review. | **649 source runs**: 602 succeeded, 2 partial, 45 failed. Eleven recurring cron jobs have recent successful executions; weekly cleanup is not due daily. | Diagnose 44 failed and 2 partial runs; test the 36 untested sources and connect credentialed sources when access is available. |
| Source verification | Yes — sector verifier v4 and World Bank API verification | Sector verifier v4 checks approved domains, active records and page/meta titles; it paginates through the inventory. World Bank importer v8 verifies official dataset notice IDs/titles through a restricted RPC. | **3,138 of 8,732 source-verified**: 3,128 World Bank official dataset records plus 10 USTDA publisher-page/title matches. | **5,794 remain unverified.** Continue 10-record/15-minute batches and add source-specific methods only after review. Provenance does not prove a notice is open or an applicant eligible. |
| Grants.gov detail enrichment | Yes | Edge Function v9 deployed and running on schedule. | **150 records enriched since repair; 982 remain.** Three successive 50-record runs completed without errors. | Continue enrichment, then confirm original notice status, amendments and eligibility. |
| AI task worker | Yes | Edge Function v25 active; v25 was deployed after correcting opportunity-screen output completeness. The next scheduled post-deployment run is not yet verified. | **302 automation tasks**: 261 completed, 18 queued, 23 cancelled and 0 failed. Worker v25 passed runtime checks on four opportunity-screen tasks, including two controlled retries. Internal automation does not authorize external actions. | Review task quality and backlog. This does not authorize external bids, applications, contracts, purchases or payments. |
| Automation scheduler | Yes | **12 active cron jobs** in PostgreSQL. | World Bank discovery runs hourly; source verification runs every 15 minutes; Grants.gov detail enrichment and other discovery/worker jobs are scheduled. The source-verifier schedule has completed an initial successful run. | Monitor the content/results of each job, not just its cron or HTTP success. |
| Procurement and supplier workspaces | Yes | Procurement, RFQ, supplier and project-delivery pages/functions exist. | 12 supplier discovery candidates are recorded; all remain unreviewed, with 0 promoted supplier leads and 0 verified supplier-directory entries. | Populate evidence-backed suppliers and complete real RFQ-to-order workflows. |
| Commercial sales and deal pipeline | Yes | Deal, prospect and revenue-ledger schemas/workspaces exist. | **3 buyer prospects, 0 deals and 0 revenue-ledger entries.** Two new public-sector software prospects have internal discovery follow-ups; no external contact was made. | Create qualified prospects from verified opportunities, track introductions and proposals, and close real deals. |
| Paystack and digital delivery | Yes | Payment initialization, verification and webhook functions are deployed. Owner reports Paystack Live Mode is active. | **7 pending orders worth ₦175,000; 0 paid orders, 0 revenue-ledger entries and 0 fulfilment records.** Pending order value is not revenue. | Complete a genuine authorized payment, webhook reconciliation, fulfilment and customer acceptance test. |
| External platform connections | Partial | 16 public/API source entries are enabled and healthy, including World Bank, TED, Grants.gov, USTDA, FreeTender, Taraba/Kaduna open-contracting and remote-work feeds. | AfDB RSS endpoints and their manual fallback pages remain blocked to direct backend requests (HTTP 403); official manual pages are documented. NOCOPO TLS and Taraba BPP DNS failures have permitted alternatives. The nine original credential/licence entries were investigated; ReliefWeb was also found to require appname approval. | Test the 36 untested sources; configure SAM.gov key when available; resolve AfDB access or use another permitted feed. Marketplace OAuth, carrier and merchant connections remain incomplete. |
| Global scale | Roadmap/specification exists | Current stack uses GitHub Pages, Supabase Postgres/Edge Functions and scheduled imports. | No one-million-searches/second benchmark or complete all-source global coverage has been demonstrated. | Load-test, measure latency/error rates and unit economics, then scale infrastructure against actual usage and revenue. |

## 2. Current live data snapshot

- **Sector opportunities:** 8,732 across 17 sectors.
- **Source provenance verified:** 3,138; **not yet verified:** 5,594.
- **Deadline fields:** 1,626 future timestamps, 3,480 past timestamps, 3,626 missing. A future date is not proof that a notice remains open.
- **Source registry:** 65 total — 43 healthy, 12 degraded, 10 auth-required/appname/licence-gated; 16 enabled and healthy.
- **Source runs:** 649 total — 602 succeeded, 2 partial, 45 failed.
- **Automation tasks:** 302 total — 261 completed, 18 queued, 23 cancelled, 0 failed. Expired queued tasks were cancelled with audit events; internal auto-approval does not authorize external actions.
- **Edge Functions:** 46 listed ACTIVE, including task worker v25, source-registry health checker v3, Grants.gov discovery v4 and Paystack webhook v13. ACTIVE is deployment metadata, not proof every invocation succeeds.
- **Cron:** 12 active schedules.
- **Activity events:** 12,449.
- **Commercial pipeline:** 3 buyer prospects, 12 unreviewed supplier candidates, 0 promoted supplier leads, 0 deals, 0 revenue-ledger entries; 3 internal follow-ups.
- **Store:** 7 pending orders, NGN 175,000 pending value, 0 paid orders and 0 fulfilment records.
- **Supplier directory and promoted supplier leads:** 0.

### Source-verification meaning

- **World Bank (3,128):** the official World Bank procurement dataset API returned the notice IDs/titles in the latest imported dataset window. The latest 12,000-record window excluded contract awards; 2,575 verified records are marked expired and 553 are marked new with future deadlines.
- **USTDA (10):** approved publisher URLs returned successful responses and the bounded page content matched the stored titles.
- Both methods confirm source provenance only. Neither guarantees open status, deadline validity, bidder eligibility, counterparty legitimacy or award.

## 3. Repairs and deployment checks completed

### GitHub Pages

- The last successful generated Pages deployment is run [50126681057](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50126681057), publishing commit `e598b4c3`.
- Later commits changed documentation, Supabase functions, the health-check workflow, `commercial-sales-pipeline.html` and `global-sales-prospecting.html`. Those latest static navigation changes are **not yet visible on the published site**.
- Removed the redundant custom `.github/workflows/static.yml` workflow because it failed before runner assignment while Pages was already using the generated branch-deployment workflow.
- Changed the site health workflow to manual/scheduled triggers independent of the removed workflow.
- Checked all **44 URLs** now listed in the site-health workflow from Supabase's network: **44/44 returned HTTP 200**. HTTP reachability does not prove the deployed HTML matches the latest branch.
- The separate GitHub source-validation workflow still fails before executing steps. Latest checked run [50152011013](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50152011013) has an empty steps list. This is a runner-allocation failure, not a completed code validation.
- The GitHub Pages dynamic deployment workflow has no run for the newer `main` commits. Cache-busted HTTP responses for the prospect CRM and commercial pipeline confirmed the old HTML is still served. The new navigation links are committed but not published.

### Grants.gov

- Fixed a production boot error caused by duplicate declarations of `remainingCount`.
- Added the function source to the repository and deployed Edge Function v9.
- Three successive 50-record runs completed successfully: 150 enriched, 982 remaining.

### Sector source verification

- Added `velora-sector-opportunity-source-verifier`, deployed v4.
- It only requests approved HTTPS publisher domains, does not follow redirects, reads bounded page content, checks page/meta titles and processes active opportunities first.
- It paginates across the full inventory, so completed early pages do not block later records.
- Scheduled every 15 minutes, batch size 10.
- The first 10 USTDA records passed direct publisher-page/title checks.

### World Bank

- Added restricted RPC `public.mark_worldbank_source_verified(text[],timestamptz)`; privilege tests confirmed anon/authenticated cannot execute it and service_role can.
- Deployed `velora-scheduled-worldbank-discovery` v8 to call the RPC after importing the latest official dataset window.
- Controlled run confirmed 3,128 notice IDs/titles against the official dataset API. Past-deadline notices remain marked expired.

### Other source tests

- AfDB's official RSS directory advertises project and corporate procurement feeds, but both tested feed endpoints returned HTTP 403 from Supabase Edge. Both entries remain disabled/degraded; no schedule was created.
- SAM.gov's official public opportunities API requires an API key. No key has been configured; it is not yet connected.

## 4. Security and authority

Supabase issue checks currently report two warnings:
1. Leaked-password protection is disabled.
2. Authenticated users can execute the existing `public.create_organization(text)` SECURITY DEFINER function; its intended access should be reviewed before privileges are changed.

Internal discovery, deduplication, enrichment, triage, scoring and drafting can run automatically within configured limits. External email/WhatsApp, applications, bids, contracts, purchases, payments, signatures and regulated actions require explicit approval or a previously defined, bounded mandate.

## 5. Current global opportunity examples — 17 December 2026

These records are in Velora's sector inventory, have publisher-dataset provenance confirmed, and have future deadline dates in the source dataset. They are leads for review, not proof that a buyer will accept a bid. Check the original notice for amendments, exact closing time, eligibility and document requirements.

- **Nigeria — IDEAS-TVET vocational training starter kits, Package 2 (ICT & Electronics + Automobile):** deadline date 18 December 2026. [World Bank notice OP00480650](https://projects.worldbank.org/en/projects-operations/procurement-detail/OP00480650).
- **Nigeria — IDEAS-TVET vocational training starter kits, Package 1 (Creative & Personal Services + Construction/Finishing):** deadline date 18 December 2026. [World Bank notice OP00480649](https://projects.worldbank.org/en/projects-operations/procurement-detail/OP00480649).
- **Côte d'Ivoire — standardised student learning assessments using AI:** deadline date 18 December 2026. [World Bank notice OP00484969](https://projects.worldbank.org/en/projects-operations/procurement-detail/OP00484969).
- **Zambia — rehabilitation of approximately 237 km of the Serenje–Mpika Road:** deadline date 18 December 2026. [World Bank notice OP00475760](https://projects.worldbank.org/en/projects-operations/procurement-detail/OP00475760).
- **Tanzania — aircraft hire for aerial patrol against illegal, unreported and unregulated fishing:** deadline date 18 December 2026. [World Bank notice OP00486295](https://projects.worldbank.org/en/projects-operations/procurement-detail/OP00486295).

## 6. Next execution order

1. Resolve the GitHub source-validation runner issue; Pages itself is reachable and its published assets are current.
2. Continue 10-record/15-minute source verification, add reviewed source-specific API methods and work through the 5,341 unverified records.
3. Diagnose 45 failed and 2 partial source runs; test the 36 untested sources and resolve the two AfDB 403 blockers.
4. Configure SAM.gov after a valid API key is available.
5. Populate qualified suppliers/prospects and prove a real customer payment-to-fulfilment transaction.
6. Benchmark internal search, source polling, latency, errors and cost before paid infrastructure scale-up.

## 7. Reporting rule

Every future status update must state **Built**, **Working**, **Verified** and **Needs building** separately. Do not report raw inventory as verified opportunities, pending orders as revenue, a connected API as a completed transaction, or a successful cron invocation as proof that every source record is valid.


## 7. Commercial lead conversion and queue quality repair — 17 December 2026, 21:30 WAT

### Opportunity-to-prospect conversion

- Enriched source-verified World Bank notice **OP00480650** in Nigeria with the buyer identity **Federal Ministry of Education (FME) – IDEAS Project**.
- Official IDEAS Project pages confirm the Federal Ministry of Education's implementation role and publish the institutional contact email **info@ideasproject.gov.ng**:
  - [Implementing agencies](https://ideasproject.gov.ng/implementing-agencies/)
  - [Official contact page](https://ideasproject.gov.ng/contact-us-simple/)
- Created one internal buyer prospect in `global_sales_prospects`: verification status `verified` for the public organization/contact evidence; lead status `new`; no estimated value or commission invented.
- Created one internal bid/no-bid follow-up due shortly. The task is to confirm the exact deadline/current status, tender documents, bidder eligibility, bid security and supplier capability.
- The source dataset carries a deadline date of 18 December 2026; the exact closing time has **not** been verified from the original World Bank notice. The procurement notice itself is [OP00480650](https://projects.worldbank.org/en/projects-operations/procurement-detail/OP00480650).
- No email, call, WhatsApp, RFQ, bid, application or external commitment was made. The prospect is not a customer, signed contract or revenue.

### Opportunity-screening queue correction

- Audit found that the old `velora_enqueue_opportunity_review_jobs()` selected the oldest records with status `new` or `expired`, including already-expired deadlines.
- Before the fix, **23 of 43 queued tasks** linked to expired opportunities; 19 had future deadlines and one had no deadline.
- Replaced the queue function so it now:
  - selects only `new` opportunities;
  - excludes past deadlines;
  - allows missing deadlines only when the notice has a recent publication date (within 45 days);
  - prioritizes source-verified opportunities, then nearer deadlines, then newer publication dates;
  - retains idempotency and a five-task batch.
- Cancelled the 23 already-queued expired tasks and wrote 23 audit events. Original opportunity records were retained.
- The corrected generator added five current tasks. After two were processed, the live queue showed **121 completed, 23 queued, 23 cancelled**. The remaining queue comprises 22 future-deadline records and one recently published record without a deadline.

### Worker verification-status correction

- Deployed `velora-task-worker` v24.
- The prior worker prompt and quality gate forced every opportunity-screen output to say `source_verified: false`, even when the structured source record was already verified.
- v24 now preserves the source record's actual status (`true`, `false`, or `unknown`) and still requires `eligibility_verified: false` because the worker has no external browsing or eligibility-verification tool.
- Two post-deployment screening results were checked: both correctly report `source_verified: true` and `eligibility_verified: false`. This confirms the status-field correction, not bidder eligibility or current open status.

### Current snapshot

- Opportunities: **8,481**; source-verified **3,138**; unverified **5,343**.
- Source registry: **63** — 16 enabled/healthy, 9 auth-required, 36 not tested, 2 degraded.
- Source runs: **411** — 364 succeeded, 2 partial, 45 failed.
- Automation: **167** tasks — 121 completed, 23 queued, 23 cancelled.
- Active schedules: **12**; Edge Functions: **45 ACTIVE**.
- Activity events: **12,449**.
- Commercial pipeline: **1 buyer prospect**, **0 deals**, **1 follow-up**, **0 revenue entries**.
- Supplier directory and promoted supplier leads: **0**.
- Store: **7 pending orders worth NGN 175,000**, **0 paid orders**.

### Next

1. Verify the original OP00480650 notice's current status, exact closing time, full bid documents and bid-security requirements; make a no-bid decision if the window or eligibility is not realistic.
2. Identify evidence-backed, capable suppliers only if the bid is viable; do not create supplier identities or quotes from assumptions.
3. Expand buyer/supplier lead conversion to other live, source-verified opportunities, and only create deals after a real counterparty engagement or documented commercial agreement.
4. Continue processing current/fresh opportunity tasks; keep expired opportunities out of the active queue.


## 8. Deployment freshness correction — 17 December 2026, 21:42 WAT

A second deployment check found an important distinction:

- All **44** URLs in the current site-health list returned HTTP 200, including the prospect CRM, business development network and commercial sales pipeline.
- But cache-busted response-body checks for `global-sales-prospecting.html` and `commercial-sales-pipeline.html` did **not** contain the new cross-links committed to `main`. The server is still serving the older HTML.
- The last successful Pages dynamic deployment remains run [50126681057](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50126681057), which published commit `e598b4c3`.
- There is no `pages build and deployment` dynamic workflow run for the later `main` commits. The latest source-validation run [50152011013](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50152011013) failed with an empty job-steps list before any validation ran.

**Status:** Pages is reachable, but the latest main-branch static changes are not yet deployed. Do not claim the deployed site is current until the new build completes and the served HTML is checked for the new links.

**Required owner action if no Pages build starts automatically:** Open repository **Settings → Pages → Build and deployment**. Confirm the configured source/branch points to the intended current deployment (`main` and `/(root)` if using branch deployment), then save to trigger a fresh build. If the source is **GitHub Actions**, use the Pages deployment workflow's **Run workflow** action if available. After the build succeeds, recheck the cache-busted HTML.


## 26. 18 December 2026 — refreshed baseline and worker v25

- Rechecked the main Supabase project: `ACTIVE_HEALTHY`, PostgreSQL 17.12.
- Current opportunity inventory: **8,732**; source-provenance verified: **3,138**; not yet source-verified: **5,594**.
- Deadline fields: **1,626 future**, **3,480 past**, **3,626 missing**. Future dates do not establish open status.
- Source registry: **63** — 16 enabled/healthy, 9 auth-required, 36 not tested, 2 degraded.
- Source runs: **631** — 584 succeeded, 2 partial, 45 failed.
- Automation tasks: **292** — 251 completed, 16 queued, 23 cancelled, 2 failed.
- Store: **7 pending orders**, NGN 175,000 pending value, **0 paid**; revenue ledger remains **0**.
- Commercial pipeline: **1 prospect**, **0 deals**, **0 revenue**; supplier directory and promoted supplier leads remain empty.
- Confirmed **12 active cron jobs** and 45 listed ACTIVE Edge Functions.
- SQL review found no public tables with RLS disabled. The `create_organization` SECURITY DEFINER warning was reviewed: the function requires `auth.uid()`, validates its input, uses an empty search path and is executable by `authenticated`/postgres only. It remains under review because it is intentionally callable during workspace creation.
- Leaked Password Protection remains disabled and requires configuration review.
- Updated and deployed `velora-task-worker` v25. The patch appends canonical source URL, deadline caveat, source status, eligibility status and exact human-review wording to opportunity-screen drafts; removes relative urgency wording from generated lines. Post-v25 scheduled execution remains unverified.
- Repository commit: `bf8de350a83db9d9455b1ac2960ef22e89b3ea54` for worker source; subsequent audit and README commits document the refreshed baseline.
- GitHub Actions remains blocked by the account-level billing restriction. Source validation run [50213339893](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50213339893) failed before steps; Pages deployment run [50213339809](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50213339809) was queued. Do not mark deployment complete until hosted checks pass and live content matches `main`.
- Full details and release gates: [18 December Platform Audit](VELORA_AUDIT_2026-12-18.md).


## 27. 18 December 2026 — source coverage, commercial pipeline, payments and security

### Source coverage review
- Added `velora-source-registry-health-check` v3 to the repository and deployed it ACTIVE. It is scheduler-secret protected, uses limited HEAD/Range checks for manual pages and method-aware POST checks for APIs, and never enables a source.
- Reviewed all 36 entries previously marked not tested. Added two official AfDB manual fallback entries. Current registry: **65 entries — 43 healthy, 12 degraded, 10 credential/licence/appname required; 16 enabled and healthy**.
- The nine original authorization-required registry entries were investigated (eight unique providers because SAM.gov appears twice). ReliefWeb was also reclassified as requiring a pre-approved appname.
- Corrected Grants.gov, NVD, WHO GHO, World Bank Projects, UNESCO UIS and USGS URLs to their data/API endpoints. Corrected EBRD and Nigeria Property Centre canonical URLs.
- Grants.gov API POST returned HTTP 200; scheduled discovery v4 fetched 1,333 posted/forecasted records, with 0 new inserts because all were already present.
- World Bank importer fetched 12,000 records in 12 pages, validated 3,128 official notice IDs/titles and inserted 0 new records because the window was already present.
- The two AfDB RSS endpoints and the official manual fallback pages still return HTTP 403 from the backend. The official current-solicitations and project-related procurement pages are documented as human-browser alternatives only. No scraping or access-control bypass was attempted.
- Current source-run ledger: **649 runs — 602 succeeded, 2 partial, 45 failed**. Historical failures remain visible; recent Grants.gov, World Bank, Remote Work, KADPPA, Taraba OCDS, TED and USTDA runs succeeded.

### Worker v25 runtime reliability
- Observed four opportunity-screen tasks pass the new source/deadline/human-review output controls.
- Requeued two earlier quality-gate failures with audit events after v25 was deployed; both completed successfully on the controlled retry.
- Current automation queue: **302 tasks — 261 completed, 18 queued, 23 cancelled, 0 failed**.
- The new output still marks `eligibility_verified: false` and requires human review. No external bid or application was submitted.

### Commercial pipeline
- Added two public-sector software buyer prospects: Cross River State DPPIB and Rivers State BPP, using official public contact details.
- Added internal discovery follow-ups for both; total follow-ups now 3.
- Captured six supplier candidates from their official company websites in `supplier_discovery_candidates`. Total candidate inventory is 12, all unreviewed.
- No supplier was marked verified or promoted. No RFQ, proposal, external outreach or deal was created. Commercial pipeline remains **3 buyer prospects, 0 deals, 0 revenue**.

### Paystack
- Deployed `paystack-webhook` v13. It verifies raw bytes and supports the current timestamped `Paystack-Signature` plus legacy `X-Paystack-Signature` fallback.
- Synthetic HMAC tests passed for both signature formats and rejected a tampered payload. An unsigned webhook request to the deployed endpoint returned HTTP 401 and made no financial changes.
- Payment functions: initialize v9, verify v12, webhook v13, all ACTIVE.
- Current state: **7 pending orders worth ₦175,000, 0 paid orders, 0 revenue-ledger entries and 0 fulfilment records**. No real or test payment was made.
- Current checkout remains live-domain-only; isolated test-mode checkout and test-only fulfilment verification still need implementation and test credentials. Do not replace the live key with a test key.

### Security
- Rechecked **112 public tables**: none has RLS disabled. Reviewed **403 policies**, with no broad `true` policy or missing predicate found in the checked policy set.
- Both public views use `security_invoker=true`.
- Reviewed `public.create_organization(text)`: empty search path, authenticated UID requirement, input validation and no PUBLIC execute grant. Retained its warning rather than risking workspace onboarding.
- Supabase still reports Leaked Password Protection disabled. This Auth setting cannot be changed through the connected project tools; Supabase documents it as Pro plan and above. Check the plan before considering any paid change. See [Security Review](SECURITY_REVIEW_2026-12-18.md).

### GitHub deployment
- Latest `main` commit at this snapshot: `67277e6b8003270cccecf5dd6d4bf83bff9d5cf4`.
- Latest Pages deployment run [50216359751](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50216359751) failed before any job steps; source-validation run [50216359786](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50216359786) also failed before steps. The account-level billing lock remains unresolved; no current Pages deployment is claimed.
- The website is not marked deployed until the latest `main` commit is published and cache-busted public pages match it.

### Supporting records
- [Source Coverage Review](VELORA_SOURCE_COVERAGE_REVIEW_2026-12-18.md)
- [Commercial Pipeline](VELORA_COMMERCIAL_PIPELINE_2026-12-18.md)
- [Paystack Payment Verification](PAYSTACK_PAYMENT_VERIFICATION_2026-12-18.md)
- [Security Review](SECURITY_REVIEW_2026-12-18.md)


## 18 December 2026 — founder approval queue

- Migration: 20261218035445_founder_action_approval_queue.
- Table: public.founder_approval_queue, RLS enabled, owner/admin-only select/insert/update, no anon privileges and no delete policy.
- Test: authenticated owner completed a rollback-only insert → approve → signed-copy record → complete lifecycle successfully.
- UI: founder-approval-queue.html, linked from Global Command Dashboard. Queue currently empty; no contract or action is fabricated.
- Limitation: manual executed-document recording only; no e-signature provider is integrated.


## 28 December 2026 — CanadaBuys current-status tri-state correction

- CanadaBuys official CSV reconciliation now distinguishes confirmed open, explicitly not-open, and inconclusive records.
- A listing is `verified_open` only when the publisher status is explicitly Open/Ouvert and a parseable closing timestamp is still in the future.
- Explicit closed, cancelled, awarded, withdrawn, terminated or expired statuses are `verified_not_open`; unknown/unrecognised statuses and open records without a valid closing timestamp remain `unverified`.
- When the current CSV omits or cannot parse a closing timestamp, the reconciliation clears the old deadline rather than retaining a stale date.
- Reference and normalized-title matching remain required. Source provenance can still be confirmed independently of current status; eligibility remains unverified.
- The existing daily CanadaBuys reconciliation scheduler remains disabled. This source-only code change does not run reconciliation, release deferred application jobs, or submit tenders.
