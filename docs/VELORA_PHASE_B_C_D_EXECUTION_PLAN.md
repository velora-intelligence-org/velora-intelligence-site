# Velora Phase B–D: Global Connectivity, Autonomous Delivery & Revenue Operations

**Status:** Implementation blueprint / control specification  
**Date:** 22 December 2026  
**Scope:** Extend the existing Velora Intelligence system. This document does not authorize external submissions, contracts, payments, provider account creation or production mutations.

## Non-negotiable operating rules

1. Preserve existing pages, database objects, migrations, Edge Functions, workflows and working user journeys. Extend rather than replace. Every schema change must be additive, reversible where practical, and covered by regression tests.
2. Velora is an AI-powered business/service provider. Do not impersonate an individual worker or claim unverified staff, credentials, licences, facilities, references, past performance, integrations or completed work.
3. Prioritize paid company deliverables and scalable services: software, data processing, research, reports, automation, procurement/supplier matching, logistics coordination, digital products, licensing and disclosed referral/affiliate outcomes. Ordinary employment, shifts, attendance-based roles and personal-labour gigs are outside this revenue pipeline.
4. Classify each opportunity as `ai_executable`, `ai_assisted` or `human_dependent`. Deprioritize human-dependent work and state the exact human/partner dependency.
5. A provider is not connected because it appears in a registry. Track discovery, official documentation reviewed, access requested, credentials authorized, connection tested, read scope tested, write scope approved, production enabled and revoked as separate states.
6. Never bypass provider terms, CAPTCHA, MFA, rate limits, access controls or platform restrictions. Use official APIs, approved partner routes or an explicitly authorized browser workflow only.
7. External proposals, applications, binding price/terms, signatures, paid registrations, purchases, refunds, payouts and disclosure of sensitive information require owner approval. Never mark an application submitted without an actual platform response and receipt/reference.
8. Distinguish projected, quoted, contracted, invoiced, paid and cash-reconciled amounts. A listing, application, award announcement, unsigned contract or manual payment entry is not verified cash revenue.

## Existing foundation to reuse

- `platform-connections.html`: provider/account registry and connection status.
- `developer-access-centre.html`: provider access request and owner approval.
- `commerce-integrations.html` and `docs/COMMERCE_CONNECTOR_FOUNDATION.md`: commerce connector foundation and Vault-backed credential direction.
- `docs/GLOBAL_MARKETPLACE_CONNECTORS.md`: marketplace access assessment and restrictions.
- `global-opportunity-discovery-source-reliability-engine.html`, opportunity source verifiers and procurement import functions: source evidence and discovery.
- `commercial_applications`, `commercial_contracts` and associated lifecycle migrations: company application/contract states.
- `project-delivery-workspace.html`, `velora-delivery-update`: project tasks, delivery evidence and acceptance.
- `customer-billing-invoice-builder.html`, `project_payment_records`, Paystack initialization/verification and revenue intelligence pages: invoices and payment tracking.
- Existing RLS, organization ownership checks, audit events, approval gates and source validation tests.

Before adding a duplicate, inspect the current schema, function, UI and navigation. Reuse or extend the canonical implementation.

## Phase B — Global platform connectivity

### B1. Provider capability registry

Maintain one provider record per provider and capability, with:
- provider key, canonical name, category, supported countries/regions and currencies;
- official documentation, terms, developer registration and application URLs;
- API/partner/browser access mode and official evidence reviewed_at;
- required OAuth scopes, approval prerequisites, sandbox availability and rate-limit notes;
- connector lifecycle state, connection health, last successful test and last error;
- read/write capability flags, owner approval record and secret Vault reference (never raw secrets);
- source provenance, review date, reviewer and next action.

Suggested capability categories: procurement/tenders, supplier networks, freelance/agency contracting, digital products, app/software marketplaces, affiliate/referral, logistics/freight, commerce/ecommerce, payments/invoicing and cloud/software APIs.

### B2. Priority connector waves

**Wave 1 — lower-friction official routes**
- WooCommerce REST API: merchant-generated credentials; read-only catalogue/order sync first.
- Shopify: merchant-authorized OAuth and approved scopes; use the existing Shopify work if present.
- eBay Sell APIs: seller-authorized inventory/order workflows.
- Public procurement APIs/feeds already in the repository: TED, World Bank and AfDB; improve evidence, freshness, pagination and reconciliation before adding more.
- Affiliate networks/programmes: track application/approval and referral attribution; do not assume approval or commission rates.

**Wave 2 — partner-gated or enterprise providers**
- Amazon SP-API, Alibaba.com Open Platform, Walmart Marketplace, TikTok Shop, Jumia and Mercado Libre.
- Upwork, Fiverr, Freelancer.com, PeoplePerHour, Guru and Contra only through documented approved access. Do not infer that a public API supports proposal submission.
- SAP Ariba and other supplier portals only through official onboarding/API or authorized user session.
- Carrier/freight networks only after country coverage, account eligibility, service availability, API access and liability terms are confirmed.

**Wave 3 — long-tail ecosystem**
- Additional country procurement portals, regional supplier directories, affiliate programmes, digital-product marketplaces and logistics providers.
- Add a provider only when an official issuer/platform source, supported workflow and next action are recorded.

### B3. Connector contract

Every connector must implement:
- owner/workspace authorization and least-privilege roles;
- OAuth state/nonce and PKCE where supported; exact redirect allowlist;
- secrets stored in Supabase Vault or equivalent; only secret reference in application tables;
- read-only health check and sandbox/test fixtures before writes;
- normalized records preserving provider IDs, original payload/evidence, currency and timestamps;
- idempotency keys, webhook signature verification, pagination, provider quotas, bounded retries, exponential backoff, dead-letter and replay controls;
- per-tenant audit events, sanitized logs, disconnect/revoke and credential rotation;
- explicit mutation policy for listing publication, price/stock edits, orders, refunds, shipment confirmation and other write actions.

A connector is **live-tested** only after a successful authenticated test against the provider and a recorded timestamp/evidence. UI labels must not imply otherwise.

## Phase C — Autonomous delivery

### C1. Contract-to-delivery gate

A delivery workspace may be activated only after an owner-approved written agreement, platform contract or purchase order is recorded. Capture:
- legal parties and authorized signatories;
- scope, deliverables, exclusions, acceptance criteria, milestones and due dates;
- price, currency, tax, payment schedule, invoicing requirements and expense limits;
- IP ownership/licensing, confidentiality, data protection and subcontracting permissions;
- liability, warranties, service levels, termination and dispute terms;
- buyer contact and evidence source.

Unsigned terms, award notices and verbal promises remain pre-contract states. Do not sign or accept terms automatically.

### C2. Delivery workflow

1. Parse the approved scope into deliverables, tasks, dependencies and acceptance criteria.
2. Generate a delivery plan, schedule, risk register and resource/tool requirements.
3. Create an evidence-backed work folder with version history and source citations.
4. Produce drafts, code, datasets, reports, workflow configurations or other contract-specific artifacts using available authorized tools.
5. Run substantive QA: requirement coverage, factual/source checks, data validation, security/privacy review, code tests, reproducibility and format checks as relevant.
6. Separate automated QA from human specialist review. Mark blocked tasks and required human/partner actions clearly.
7. Prepare a client handover package, release notes, evidence index and invoice draft.
8. Record delivery only with evidence. Record buyer acceptance only with separate buyer acceptance evidence.
9. Track revisions, change requests, milestones and payment conditions without silently expanding scope.

### C3. AI execution classification

- **AI-executable:** all required work can be produced with currently available, authorized tools and verified capabilities; still requires QA and owner release.
- **AI-assisted:** AI can produce a material part, but named specialist, partner, physical operation, provider access or client approval is required.
- **Human-dependent:** the core value requires personal attendance, licensed professional judgement, physical work, identity-bound representation or unavailable specialist execution. Deprioritize from the autonomous revenue queue.

Never label a service AI-executable solely because AI can draft a plan for it.

## Phase D — Revenue command centre

### D1. Financial state model

Keep separate ledgers/fields for:
- opportunity published value (source-stated, not Velora revenue);
- proposed/quoted value (not accepted);
- contracted value (written agreement verified);
- invoiced amount (invoice issued);
- payment pending/processing;
- payment received (provider-verified or evidence-backed manual record, explicitly labelled);
- reconciled cash (matched to bank/payment-provider evidence);
- commission expected, attributed, approved, payable and received;
- direct delivery cost, platform fees, payment fees, tax, partner costs and other operating costs.

Calculate gross profit and margin only from actual reconciled receipts less recorded attributable costs. Show currency separately; do not sum currencies without an identified exchange-rate source and timestamp.

### D2. Submission evidence

A submission event requires:
- organization, opportunity and provider IDs;
- owner approval and approver timestamp;
- submission route and URL;
- submitted payload/document hashes or attachment references;
- provider confirmation, receipt ID, timestamp or equivalent evidence;
- response state and follow-up date.

Drafted, queued, opened and handoff states are not submitted. Browser automation must pause on CAPTCHA, MFA, identity attestations, fees, binding declarations or uncertain final-submit behavior.

### D3. Contract and delivery metrics

Show distinct counts and amounts for:
- opportunities discovered, source-verified, open-verified and eligible;
- proposals drafted, owner-approved and actually submitted;
- receipts, responses, shortlists, awards, contracts reviewed and signed;
- active delivery projects, milestones due/overdue, deliverables submitted and accepted;
- invoices issued, outstanding, overdue, payments received and reconciled;
- affiliate clicks, attributed conversions, approved commissions, payable commissions and received commissions;
- actual costs, gross profit and gross margin.

Do not treat clicks, applications, awards, contract value or unpaid invoices as revenue.

### D4. Reconciliation controls

- Use provider transaction IDs, invoice IDs and bank/payment references as idempotent matching keys.
- Preserve source records and correction history; never overwrite evidence silently.
- Distinguish Paystack-verified transactions from manual receipts and external bank statements.
- Record currency, gross amount, fees, net amount, transaction state and timestamps.
- Flag duplicate, partial, reversed, refunded, disputed and unmatched payments.
- Require owner review for adjustments, write-offs, refunds and payout changes.

## Cross-phase acceptance criteria

A feature is not complete merely because a page or database table exists. Completion requires:
1. implementation linked to the existing navigation and workspace model;
2. authorization/RLS tests and organization-isolation checks;
3. source/provider evidence and honest status labels;
4. unit/contract tests and regression tests for existing features;
5. sandbox or read-only integration test where provider access permits;
6. failure handling, audit logs and operational documentation;
7. a successful deployment and post-deployment smoke test;
8. no unapproved external commitment or financial mutation.

## Implementation sequence

1. Audit current pages, migrations, Edge Functions and RLS to identify canonical tables and missing links.
2. Build a provider capability/readiness view over existing provider registry; avoid duplicate provider tables.
3. Complete one end-to-end low-risk connector (read-only) with real provider authorization and tests before expanding.
4. Link qualified commercial applications to approved contract and delivery workspace records.
5. Add evidence-backed invoice/payment/commission reconciliation to the existing revenue command centre.
6. Add dashboards only after data sources and state transitions are verified.
7. Expand provider coverage in waves, documenting unavailable APIs and access prerequisites.

## Reporting standard

Every progress report must separate: code committed, PR opened, checks passed/failed, deployed, provider connected, live-tested, submissions sent, contracts signed, deliverables accepted, invoices issued, cash received and costs incurred. Never claim a later state from an earlier one.
