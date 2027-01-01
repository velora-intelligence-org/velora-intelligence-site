# Velora Intelligence

**AI-powered Operating System for Global Commerce.**

Velora is a multi-sector commerce, procurement, sourcing, opportunity intelligence, logistics and service-delivery platform. This repository contains the public GitHub Pages website and its connected Supabase Edge Function source.

## Revenue-first applications and contract-only rule

The [Revenue, Applications & Contract-Only Operating Policy](docs/REVENUE_APPLICATION_AND_CONTRACT_POLICY.md) governs every sector and country. Velora prioritises paid work it can genuinely deliver, automatically researches and prepares qualified applications, and tracks the full path from discovery through signed contract, delivery, invoice and reconciled payment. Applications, awards and pipeline value are never reported as signed contracts or cash revenue. No AI or automation may sign contracts, accept binding terms, pay bid fees or make legal declarations; those require explicit approval and the authorised signatory. Unpaid/speculative work and vague commission promises are rejected or flagged.

## Global opportunity collection standard

The [Global Opportunity Collection Policy](docs/GLOBAL_OPPORTUNITY_COLLECTION_POLICY.md) is the release standard for all countries and sectors. Freelance and independent-contractor opportunities are first-class records, alongside tenders, grants, consulting, remote contracts, supplier registrations, partnerships and commission-based deals. Every record must preserve source evidence, deadline/submission route, eligibility/qualification, published value, partnership route, verification status and next action; unknown fields must be explicitly marked unknown rather than invented.

## 2027 execution roadmap

The [Velora 2027 Global Commerce Operating System Roadmap](docs/VELORA_2027_ROADMAP.md) defines the commercial strategy, global multilingual discovery architecture, revenue engines, phased execution, search-scale benchmarks, operating metrics and current verified baseline. The $1B ambition and 1M queries/second are stretch goals, not current performance claims or guaranteed outcomes.

## Universal work coverage

Velora's task worker supports a broad work catalogue across technology, creative services, research, data, administration, customer operations, sales, recruitment, education, finance operations, engineering, construction, agriculture, procurement, logistics, supply chain, public-sector workflows and general professional tasks. Cybersecurity is one capability among many. See the [Universal Work & Business Task Catalogue](docs/VELORA_UNIVERSAL_WORK_CATALOG.md). The worker currently drafts and quality-checks internal deliverables; external actions require separately authorized integrations and are not implied by task support.

## Master platform specification

The [Velora Master Platform Blueprint](docs/VELORA_MASTER_PLATFORM_BLUEPRINT.md) is the canonical specification for the 17 sector engines, shared operating lifecycle, integration targets, architecture, existing assets, corrections and acceptance gates.

## Personal Job Copilot

- [Open Velora Job Copilot](https://velora-intelligence-org.github.io/velora-intelligence-site/job-copilot.html) — responsive, installable PWA shell for global opportunity tracking, application limits and automation preferences.
- [Open Application Command Centre](https://velora-intelligence-org.github.io/velora-intelligence-site/application-command-centre.html) — evidence-based queues for confirmed submissions, prepared one-tap portal handoffs, and blocked/pending applications.
- Uses the existing Supabase application profile, opportunity and application records.
- [Velora Application Assistant browser extension](https://github.com/velora-intelligence-org/velora-intelligence-site/tree/main/browser-extension) — transfers a prepared application and tailored CV PDF to Chrome, fills supported fields, and attaches the CV on clearly labelled upload fields. It includes starter selectors for Greenhouse, Lever, Workday, SAP SuccessFactors and Ashby; these still require live validation against employer-specific forms.
- The authenticated `velora-browser-application-package` Edge Function is deployed. It checks the signed-in user, application ownership, review status, HTTPS target and private CV link before creating the tailored PDF.
- The browser assistant is currently fill-and-review: it does not click the final Submit button or run while the browser is closed. CAPTCHA, MFA, declarations, signatures, fees and binding terms remain human checkpoints. A portal is not marked submitted until receipt evidence is recorded.
- Routine application emails are a separate channel and are used only when the opportunity specifies email as its application route.

## Current production operations

The existing Vercel production deployment and GitHub Pages site expose the same operational workspaces:

- [Global Operations Health — Vercel](https://velora-intelligence-site.vercel.app/global-operations-health.html) · [GitHub Pages](https://velora-intelligence-org.github.io/velora-intelligence-site/global-operations-health.html)
- [Global Opportunity Sweep — Vercel](https://velora-intelligence-site.vercel.app/global-opportunity-sweep.html) · [GitHub Pages](https://velora-intelligence-org.github.io/velora-intelligence-site/global-opportunity-sweep.html)
- [Global Sales Prospecting — Vercel](https://velora-intelligence-site.vercel.app/global-sales-prospecting.html) · [GitHub Pages](https://velora-intelligence-org.github.io/velora-intelligence-site/global-sales-prospecting.html)
- [Commercial Sales Pipeline — Vercel](https://velora-intelligence-site.vercel.app/commercial-sales-pipeline.html) · [GitHub Pages](https://velora-intelligence-org.github.io/velora-intelligence-site/commercial-sales-pipeline.html)
- [Proposal & Quotation Studio — Vercel](https://velora-intelligence-site.vercel.app/proposal-quotation-studio.html) · [GitHub Pages](https://velora-intelligence-org.github.io/velora-intelligence-site/proposal-quotation-studio.html)

Proposal drafts are saved only when a signed-in workspace member explicitly chooses **Save draft to Velora CRM**. Saving a draft does not send it, approve a contract, or record revenue.

## Live workspaces

- [Platform Execution Log — verified history, metrics and outstanding work](https://velora-intelligence-org.github.io/velora-intelligence-site/platform-execution-log.html)

- [Public website](https://velora-intelligence-org.github.io/velora-intelligence-site/)
- [Global Command Dashboard — 17-sector Command Centre](https://velora-intelligence-org.github.io/velora-intelligence-site/global-command-dashboard.html)
- [Global Sector & Revenue Engine](https://velora-intelligence-org.github.io/velora-intelligence-site/global-sector-revenue-engine.html)
- [Referral & AI Contract Revenue Engine](https://velora-intelligence-org.github.io/velora-intelligence-site/referral-revenue-engine.html)
- [Supplier Sourcing Workspace](https://velora-intelligence-org.github.io/velora-intelligence-site/sector-sourcing-workspace.html)
- [Operations Control Centre](https://velora-intelligence-org.github.io/velora-intelligence-site/operations-control-centre.html)
- [Store and service catalogue](https://velora-intelligence-org.github.io/velora-intelligence-site/store.html)

All workspace links above use the repository's current GitHub Pages base path.

## Platform capabilities prepared

- 17-sector opportunity and revenue data model.
- Geographic source coverage registry: ISO 3166-1 alpha-2 country coverage, language tags, reuse-rights review, permitted data fields, refresh intervals and rate-limit policies. Existing sources default to `unspecified` / `unreviewed` until evidenced; this does not claim worldwide source coverage.
- Global country and sector coverage workspace: 249 ISO 3166-1 country/territory reference entries linked to the 17 existing sector engines. Coverage is tracked per workspace × sector × country, with evidence, source counts, opportunity counts, restrictions and explicit `not_assessed` defaults. This is a coverage register, not a claim that every location has live source integrations.
- Supplier evidence capture, review and sourcing-lead promotion.
- Real-estate and aviation asset/transaction workspaces.
- Public opportunity importers for TED, Grants.gov, World Bank Finances One, FreeTender global tender feed, Taraba State OCDS 2026 procurement releases, Kaduna State KADPPA OC4IDS infrastructure projects, USTDA, eight remote-work/freelance public feed endpoints (Remote OK, Jobicy, Arbeitnow, Himalayas, We Work Remotely, WordPress Jobs, and Hacker News hiring/freelance via HNRSS) and Taraba/Kaduna Nigerian open-contracting data.
- Authenticated task queue, approval gates, retry/cancel controls and AI task worker.
- Portfolio draft, client delivery, acceptance and feedback records.
- Paystack checkout, transaction verification and raw-byte webhook signature verification functions.
- Audit events, tenant-scoped records and Row Level Security.

## Honest operating status

Latest direct verification: 18 December 2026. See the [Velora Verification Register](docs/VELORA_VERIFICATION_REGISTER.md), [Platform Audit](docs/VELORA_AUDIT_2026-12-18.md), [Source Coverage Review](docs/VELORA_SOURCE_COVERAGE_REVIEW_2026-12-18.md), [Commercial Pipeline](docs/VELORA_COMMERCIAL_PIPELINE_2026-12-18.md), [Supplier Due Diligence](docs/VELORA_SUPPLIER_DUE_DILIGENCE_2026-12-18.md), [Founder Approval Queue](docs/FOUNDER_APPROVAL_QUEUE.md), [Payment Verification](docs/PAYSTACK_PAYMENT_VERIFICATION_2026-12-18.md), and [Security Review](docs/SECURITY_REVIEW_2026-12-18.md). Worker v26 is deployed with deterministic individual-consultant classification and an Evidence/Assumptions fallback; its source is mirrored in the repository. One exhausted classification-failure task has been requeued for verification.

- The main sector inventory contains **8,932 records across 17 sectors**.
- **3,138 records are source-verified**: 3,128 World Bank notice IDs/titles confirmed against the official dataset API and 10 USTDA publisher pages with matching titles. **5,794 records remain unverified.** Provenance does not prove open status or bidder eligibility.
- The source registry contains **65 entries**: **43 healthy**, **12 degraded**, and **10 requiring credentials/licensing or appname approval**. All **36 previously untested sources** received a reachability review; 16 sources remain enabled and healthy. The two AfDB RSS feeds remain blocked (HTTP 403); official manual alternatives are documented. No paid feed or credential was enabled.
- The source-run ledger contains **649 runs**: **602 succeeded, 2 partial, 45 failed**. Recent Grants.gov, World Bank, Remote Work, KADPPA, Taraba OCDS, TED and USTDA runs succeeded; historical failures remain in the audit ledger.
- There are **12 active scheduled jobs** and **45 active Edge Functions**.
- The automation queue contains **312 tasks**: **272 completed, 17 queued, 23 cancelled and 0 failed** at the latest query. Worker v26 adds deterministic classification for Individual Consultant Selection notices and a source-grounded Evidence/Assumptions fallback. The previously exhausted Grants/Training Coordinator task was reprocessed successfully in one attempt: the output now correctly classifies the Individual Consultant Selection as individual work, includes Evidence/Assumptions, and preserves source_verified: true and eligibility_verified: false. Its factual accuracy and eligibility still require human review. Internal automation does not authorize external bids, contracts, purchases or payments.
- Grants.gov detail enrichment has repaired its boot error and enriched **150 records**, with **982 remaining**. Detail enrichment is not eligibility verification.
- All **44 configured website URLs** return HTTP 200 from an independent Supabase server check. However, cache-busted responses show that the last published HTML is behind the current `main` branch; the latest prospect-CRM navigation changes are committed but not yet deployed.
- The [Founder Approvals & Signatures queue](founder-approval-queue.html) now provides an owner/admin-only decision inbox for contract review, signature tracking, RFQ/proposal/outreach approval, bids, payments and fulfilment. It is initially empty because no genuine contract or action is awaiting signature. The commercial pipeline now has **3 buyer prospects**, **5 shortlisted supplier candidates**, **7 unreviewed candidates**, **5 supplier-directory records and 5 supplier leads at evidence_received status**, **0 fully verified suppliers**, **0 deals** and **0 revenue-ledger entries**. Two public-sector software prospects (Cross River DPPIB and Rivers BPP) have internal discovery follow-ups; no external outreach has been sent. Store records show **7 pending orders worth ₦175,000, 0 paid orders and 0 fulfilment records**; pending value is not revenue.
- The Paystack merchant account is approved/live. Paystack initialize v9, verify v12 and webhook v13 are active. Webhook v13 verifies raw bytes and supports current and legacy Paystack signatures. A genuine signed payment-to-fulfilment cycle is still unverified; no live or test charge was made. The project currently has 46 ACTIVE Edge Functions. See the [Payment Verification Review](docs/PAYSTACK_PAYMENT_VERIFICATION_2026-12-18.md).
- The $1B ambition and 1M searches/second are stretch goals, not present capabilities. External sources publish on their own schedules and enforce their own access limits.

## Secure digital product delivery

A private `velora-digital-products` Storage bucket is configured with owner-only upload/read/update/delete policies. The `store-digital-delivery` Edge Function provisions the bundled toolkit files and issues 10-minute signed download links only for the signed-in customer’s Paystack-verified paid digital orders. The owner-only Revenue & Delivery Control page has a provisioning action; products remain unpublished until their listings are approved. Customers use [My Downloads](my-downloads.html). See [storage policies](backend/supabase/create_private_digital_products_bucket.sql).

## Weekend revenue operations

Use the [Weekend Revenue Launch Runbook](WEEKEND_REVENUE_LAUNCH.md) for published service offers and enquiry qualification. See the [Payment Verification Review](docs/PAYSTACK_PAYMENT_VERIFICATION_2026-12-18.md) for the current test-mode and fulfilment release gates.

## Secure setup and launch

Follow [SECRETS_AND_LAUNCH.md](SECRETS_AND_LAUNCH.md) before enabling scheduled execution or payment processing. The Vault-backed schedule definitions are in [backend/supabase/activate-scheduler.sql](backend/supabase/activate-scheduler.sql).

## Quality checks

GitHub Actions is configured for static HTML, inline JavaScript, secret-literal and published-page checks. The separate source-validation workflow currently fails before executing any steps because GitHub does not assign a runner; this is not a completed validation result.

The last successful Pages deployment is run [50126681057](https://github.com/odorhenry002/velora-intelligence-site/actions/runs/50126681057), publishing commit `e598b4c3`. All 44 configured URLs currently return HTTP 200, but cache-busted response bodies show the deployed HTML is behind `main`; the latest CRM navigation changes are not yet published. No newer Pages dynamic deployment run is recorded.

The redundant custom `.github/workflows/static.yml` deploy workflow was removed. The Pages dynamic workflow has not run since commit `e598b4c3`. A fresh Pages build is required; see the [Verification Register](docs/VELORA_VERIFICATION_REGISTER.md) for the evidence and owner action.

Run the local validator with Node 20 or later:

```bash
node tools/validate-site.mjs
```

## Deployment

The public frontend is served through GitHub Pages. The last successful build is run `50126681057` for commit `e598b4c3`. All 44 configured URLs return HTTP 200, but the currently served HTML is behind `main`; latest static navigation changes remain pending a fresh Pages build. Supabase Edge Functions are deployed separately to project `gecptrxvdjwdtlktmmry`.

Never commit service-role/secret API keys, SAM.gov credentials, Gemini credentials, Paystack secrets, webhook secrets, passwords or customer data.

## Current verification and operating record

Use the [Velora Verification Register](docs/VELORA_VERIFICATION_REGISTER.md) for the latest evidence-based status. Use the [Master Execution Log](docs/VELORA_EXECUTION_LOG.md) for dated implementation history, decisions, metrics, approvals and outstanding work.


### Global tech-job operations

Velora's global remote-work importer now monitors eight public feeds every 15 minutes. The current store contains 824 remote-employment/freelance opportunity records. The Application Engine follows a strict no-CV-matching policy: it does not score, rank, filter or exclude individual jobs based on the founder profile. Current records are not necessarily live vacancies. There are zero submitted applications; the application tracker prepares and records drafts but does not yet submit forms through employer accounts. See [Global Tech Job Operations](docs/GLOBAL_TECH_JOB_OPERATIONS.md) and the [Global Marketplace Connector Register](docs/GLOBAL_MARKETPLACE_CONNECTORS.md). The [Platform Connections workspace](platform-connections.html) documents Upwork, Fiverr, LinkedIn, Indeed and other connector readiness without claiming unavailable integrations.


## Public Global Marketplace

- [Velora Global Marketplace](global-marketplace.html) — public discovery page for currently published Velora products, provider services and open buyer project briefs. Reads only listings allowed by existing public Row Level Security policies; no external marketplace account or order integration is implied.

## Universal Opportunity & Commerce Exchange

The `universal-opportunity-commerce-exchange.html` workspace brings the existing opportunity, buyer/supplier, tender, funding, supplier and source-registry records into one searchable view. It adds private buyer-demand and supplier-offer capture to `global_market_signals`, plus heuristic buyer/seller matching and non-binding introduction drafts.

The exchange deliberately reuses the existing commerce and inventory workspaces rather than creating a second product or stock ledger:
- `global-retail-wholesale-ecommerce-consumer-goods-network.html` for product, wholesale, retail, distributor and consumer-goods opportunity records.
- `commerce-integrations.html` for authorised commerce-provider connections and inbound catalogue/inventory sync controls.
- `global-discovery-orchestrator.html` for the currently implemented public-source discovery adapters.
- `global-buyer-seller-matching.html` and `global-demand-hunter.html` for existing buyer/supplier workflows.

**Coverage and rights are not assumed.** Source registry entries remain unreviewed until their access and reuse terms are checked. A successful HTTP health probe does not establish content reuse rights, completeness, freshness, eligibility or transaction availability. New leads are private and unverified by default. Public listing publication, external submissions, binding offers, orders and payments require their respective authorised workflows and human approval.


## Founder operating directives and commerce channel readiness

- [Founder Operating Directives](docs/VELORA_FOUNDER_OPERATING_DIRECTIVES.md) — standing instructions for global coverage, opportunity follow-up, commerce, revenue, platform limits, speed and delivery.
- [Global Marketplace Connectors](docs/GLOBAL_MARKETPLACE_CONNECTORS.md) — Shopify, Amazon Seller Central/SP-API and other marketplace authorization requirements.
- [Commerce Integrations & Readiness](commerce-integrations.html) — verified product catalogue, marketplace connection state and performance/delivery requirements.
- [Marketplace catalogue staging CSV](products/marketplace-catalog-staging.csv) — existing Velora offers mapped to channel fields; incomplete fields are intentionally blank and no external listing is published.
- [Universal Opportunity & Commerce Exchange](universal-opportunity-commerce-exchange.html) — unified discovery and buyer/seller workspace.


## Global marketplace launch centre

- [Global Marketplace Launch Centre](global-marketplace-launch-centre.html) — professional Velora brand profile foundation, global marketplace registration directory, official registration links and owner verification checklist. Registration links are not proof of account creation or platform approval.


## Foundation audit

- [Velora project foundation audit](docs/PROJECT_FOUNDATION_AUDIT.md) — reviewed architecture, deployment, Supabase security, OAuth, payments, discovery and launch blockers.
