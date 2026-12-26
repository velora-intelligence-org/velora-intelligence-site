# Velora Global Coverage and Source-Onboarding Standard

**Status:** Coverage contract for the existing Velora Intelligence project. This document defines worldwide scope and the evidence required to claim source connectivity. It does not claim that every source has been discovered or integrated.

## 1. Geographic coverage: every country and area

- Geographic scope is worldwide, not restricted to a home country, region, language or a source vendor's coverage.
- Use the United Nations Statistics Division (UNSD) M49 country-or-area catalogue as the geographic grouping and ISO alpha-2/alpha-3 identifier source. Use ISO 3166 for interoperable country/subdivision identifiers.
- Preserve the distinction between sovereign states, territories, statistical areas and disputed or special-status areas. M49 groupings are for statistical convenience and do not imply political recognition or legal status.
- Store separately: issuer country, project/delivery country, eligible applicant countries, eligible entity jurisdictions, subnational coverage, and remote-work eligibility.
- "Worldwide" means every M49 country/area is eligible to be represented in the registry. It does not mean an opportunity is available in every place.
- If no publisher/source is identified for a country or area, record a coverage gap as `source_not_yet_identified`; do not silently omit the geography or fabricate a local source.
- Country/area lists must be refreshed from the official source rather than hard-coded indefinitely.

Canonical references:
- UNSD M49: https://unstats.un.org/unsd/methodology/m49/overview
- ISO 3166 country codes: https://www.iso.org/iso-3166-country-codes.html

## 2. Industry and sector coverage

Use UN ISIC Rev.4 as the stable top-level cross-country industry backbone (21 sections A–U). Map local sector labels and Velora tags to these sections; preserve the source's original wording and code. Do not exclude a sector because no current adapter is available.

| Code | ISIC section |
|---|---|
| A | Agriculture, forestry and fishing |
| B | Mining and quarrying |
| C | Manufacturing |
| D | Electricity, gas, steam and air conditioning supply |
| E | Water supply; sewerage, waste management and remediation |
| F | Construction |
| G | Wholesale and retail trade; repair of motor vehicles |
| H | Transportation and storage |
| I | Accommodation and food service activities |
| J | Information and communication |
| K | Financial and insurance activities |
| L | Real estate activities |
| M | Professional, scientific and technical activities |
| N | Administrative and support service activities |
| O | Public administration and defence; compulsory social security |
| P | Education |
| Q | Human health and social work activities |
| R | Arts, entertainment and recreation |
| S | Other service activities |
| T | Activities of households as employers; undifferentiated goods- and services-producing activities of households for own use |
| U | Activities of extraterritorial organisations and bodies |

Add cross-cutting tags for AI/ML, cybersecurity, cloud, data centres, digital public infrastructure, climate/carbon, circular economy, ESG/impact, smart cities, space, robotics, advanced materials, fintech, healthtech, edtech, agritech, maritime technology, energy transition, critical minerals, local content, accessibility and research commercialisation. Tags supplement ISIC; they do not replace it. Maintain aliases and mappings to national/regional classification systems where needed.

Canonical reference: https://unstats.un.org/unsd/econstats/classifications/isic

## 3. Opportunity categories

Every source and record can support one or more categories:
- Public procurement: tenders, RFI/RFQ/RFP, EOI, framework, concessions, PPP, contract awards and subcontracting.
- Funding: grants, prizes, research awards, challenge funds, technical assistance, accelerators, loans, guarantees and blended finance. Distinguish grants from debt/equity.
- Employment: salaried, temporary, contract, remote and expert-roster opportunities.
- Freelance/professional: fixed-price, hourly, milestone, retainer, consulting, independent contractor and expert assignments.
- Supplier/commercial: vendor registration, prequalification, buyer demand, purchase orders, distribution, wholesale, sourcing and supply contracts.
- Capital/investment: venture, private equity, angel, project finance, impact investment, export credit and asset finance.
- Partnerships: consortium, JV, local partner, subcontractor, reseller, disclosed agent, referral and commission arrangements.
- Assets/projects: real estate, infrastructure, energy assets, concessions, project development and asset transactions.
- Research/innovation: research collaboration, technology transfer, IP licensing, pilots, challenge calls and academic opportunities.

## 4. Platform families

The registry must be open-ended and support every named platform without requiring a code change. Initial platform families:
1. National, state/provincial and municipal government portals.
2. Public procurement/e-procurement and public utility portals.
3. UN agencies and multilateral development institutions.
4. Regional development banks and development finance institutions.
5. Government grantmakers, foundations and philanthropic funders.
6. Employers and applicant tracking systems (ATS).
7. Freelance, consulting, expert and remote-work marketplaces.
8. B2B, wholesale, sourcing, distributor and buyer/supplier marketplaces.
9. Corporate supplier/vendor onboarding and prequalification portals.
10. Accelerators, incubators, innovation challenges and competitions.
11. Venture capital, private equity, angel, lending and project-finance platforms.
12. Affiliate, reseller, referral and channel-partner networks.
13. Universities, research institutes, expert rosters and technology-transfer offices.
14. Real-estate, infrastructure, asset-sale and concession platforms.
15. Industry associations, chambers, trade bodies and professional networks.
16. Logistics, shipping, freight, ports and trade facilitation platforms.
17. Payment, commerce, cloud, software and app ecosystems when they publish partner, marketplace or supplier opportunities.

This list is not a closed vendor list. Every platform discovered should be added as a unique source record. Never represent a family/category page as a specific opportunity.

## 5. Acquisition channels

Support and record the channel used by each platform:
- Official REST/GraphQL API.
- Open-data catalogue or bulk dataset (including CKAN/Socrata where available).
- Open Contracting Data Standard (OCDS) releases/feeds.
- RSS/Atom publisher feeds.
- Official public search and notice-detail pages where automated access is permitted.
- Public sitemap/index where permitted.
- Publisher webhooks/event subscriptions.
- Opt-in email newsletters and alerts (inbound only).
- Authorised partner/referral APIs or data-sharing arrangements.
- Human-reviewed CSV/JSON import and manual source entry.
- Direct official portal handoff for human review/submission.

OCDS is a common data model for publishing public contracting information; it is not itself a procurement portal or universal source. Preserve each publisher's original identifiers and notice URLs.

Canonical reference: https://standard.open-contracting.org/latest/en/

## 6. Platform/source record schema

Every source record must be able to store:
- Stable source ID; platform name; operator/issuer; official domain and canonical portal URL.
- Country/area scope (M49 and ISO), region/subregion, and subnational scope.
- Sector codes, cross-cutting tags, opportunity categories and platform family.
- Channel type, official endpoint/feed URL, documented API/schema version and pagination.
- Authentication method, account owner, credential scope and connection state (never store secrets in source metadata).
- Terms of use, licence, privacy, robots/access policy, data reuse and legal review status.
- Rate limits, quotas, concurrency, polling cadence, backoff and contact/escalation route.
- Adapter repository path/version, test suite, owner, last review and deployment version.
- Last checked, last successful run, last record seen, freshness SLA and source health.
- Coverage status, known gaps, unsupported fields, failure reason and incident history.
- Provenance/evidence policy, original notice URL, source reference ID and evidence-captured timestamp.

## 7. Source lifecycle states

Use separate states, not one boolean:
- `discovered`: source found, not reviewed.
- `policy_review`: terms/privacy/licensing/access review in progress.
- `documented`: official route, schema, scope and limits documented.
- `approved_for_integration`: permitted method and accountable owner confirmed.
- `sandbox_tested`: pagination, schema, limits, errors and security tests pass.
- `live_verified`: deployed connector works against the official source and captures provenance.
- `degraded`: partial, stale or repeatedly failing.
- `blocked`: credentials missing, access prohibited or unresolved blocker.
- `retired`: publisher/source discontinued; retain audit history.

Do not count discovered, directory-only, planned or sandbox-only sources as live.

## 8. Operational guardrails

- Respect terms, licences, robots policies, privacy, rate limits and access controls.
- No CAPTCHA/MFA/login/anti-bot bypass, credential sharing, paywall circumvention or scraping prohibited by publisher.
- Do not use personal data beyond a valid and documented basis.
- Keep per-source budgets, circuit breakers, concurrency caps, deterministic idempotency and retry controls.
- Preserve unknown values as null/unknown with a reason; never invent eligibility, deadlines, award amounts, contacts or commissions.
- Verify original notice and status before marking current/open; independently review eligibility before recommending an application.
- Keep human approval for external applications, bids, outreach, legal declarations, contracts, signatures, payments and financial commitments.
- Distinguish platform connected, source queried, records ingested, records verified, applications submitted, destination receipts and paid revenue.

## 9. Coverage dashboard acceptance criteria

The dashboard must report each dimension separately:
- M49 country/area universe and number with identified sources, reviewed sources, live sources and coverage gaps.
- ISIC sections/divisions and specialist tags represented by source, by opportunity and by live connector.
- Platform records by family and lifecycle state.
- Channel records by channel type and lifecycle state.
- Last successful source check, freshness SLA, degraded/blocked source counts and error rates.
- Opportunity counts split into unverified, source-verified, current/open-verified, eligibility-reviewed, expired/closed and duplicate.
- No single overall percentage may conceal a missing country, sector, platform family or channel.

## 10. Current implementation truth

At the time this framework is added:
- Geography is defined as worldwide and aligned to M49/ISO; this change does not create a complete local database of all national funding portals.
- Sector taxonomy includes the 21 ISIC Rev.4 top-level sections and cross-cutting tags.
- Platform and channel families are defined as extensible registries.
- Funding discovery has two known live API adapters: Grants.gov and EU Funding & Tenders.
- The preceding funding directory contains 34 listed institutions/portals; only two are live API-connected in that reviewed code path.
- Other source connectors and geographic coverage must be inventoried and tested individually. Do not claim every platform or country has live coverage until evidence supports it.

## 11. Acceptance tests before global coverage claims

1. Validate M49/ISO country-area ingestion, code uniqueness, alias handling and refresh.
2. Test a record for every ISIC A–U section plus cross-cutting tags.
3. Test multi-country, subnational, remote-work and unknown-geography cases.
4. Test every platform family and channel type with live, directory-only, blocked and degraded states.
5. Test policy denial, missing credentials, rate limits, pagination, partial failures and source outage.
6. Test cross-source deduplication while preserving genuinely distinct notices/lots.
7. Test provenance, deadline/timezone, eligibility and status separation.
8. Test dashboard reporting against actual source runs, not configuration counts.
9. Run two-workspace isolation tests and ensure source credentials are never exposed to clients.
10. Keep unsupported sources visible as gaps; never silently drop them.
