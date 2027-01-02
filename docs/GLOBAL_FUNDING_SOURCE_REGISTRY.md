# Global Funding Source Registry

**Status:** Initial global source catalogue committed on the feature branch. This is not a claim that every portal has an automated adapter.

## Integration states

- `live_api`: Velora's `funding-discovery` Edge Function currently has a live API adapter. At this revision this applies only to Grants.gov and EU Funding & Tenders.
- `directory_only`: official publisher portal is listed for direct discovery; Velora does not automatically query or ingest it yet.

## Coverage

The registry covers global and multilateral publishers plus national portals in Africa, North America, Latin America and the Caribbean, Europe, Asia-Pacific and the Middle East. It includes government grants, development finance, climate finance, health programmes, research funding, innovation and civil-society calls.

## Guardrails

1. A directory entry is not a discovered opportunity. Do not create an opportunity record from a generic portal homepage.
2. Do not label a result verified because a portal URL is reachable.
3. Preserve publisher, source identifier, original notice URL, evidence, published deadline/time zone, country eligibility, applicant type, funding amount/currency and application route when available.
4. Mark unknown values explicitly; never infer eligibility or award amounts.
5. Distinguish source verification, current/open-status verification and applicant eligibility verification.
6. Respect official API terms, access controls, authentication, rate limits and robots policies. No scraping behind login, CAPTCHA or anti-bot controls.
7. Add a source adapter only after its official API/feed or permitted public interface, response schema, rate limits and error behavior are documented and tested.
8. Keep human approval for applications, legal declarations, contracts and financial commitments.

## Initial source entries

- **Grants.gov** — North America; United States; Government grants. [Official portal](https://www.grants.gov/). Integration: `live_api`. United States federal opportunities.
- **EU Funding & Tenders** — Europe / Global; European Union and eligible partner countries; Public grants and tenders. [Official portal](https://ec.europa.eu/info/funding-tenders/opportunities/portal/screen/home). Integration: `live_api`. EU programmes and eligible international partners.
- **UK International Development Funding Finder** — Europe / Global; United Kingdom and eligible partner countries; Development grants. [Official portal](https://www.gov.uk/international-development-funding). Integration: `directory_only`. UK ODA funds; eligibility varies by call.
- **UK Research and Innovation** — Europe; United Kingdom; Research and innovation. [Official portal](https://www.ukri.org/opportunity/). Integration: `directory_only`. UKRI funding opportunities.
- **Government of Canada Grants and Funding** — North America; Canada; Government grants. [Official portal](https://www.canada.ca/en/government/grants-funding.html). Integration: `directory_only`. Federal grants and contributions.
- **Australian GrantConnect** — Asia-Pacific; Australia; Government grants. [Official portal](https://www.grants.gov.au/). Integration: `directory_only`. Australian Government grant opportunities.
- **New Zealand MBIE Funding** — Asia-Pacific; New Zealand; Research and innovation. [Official portal](https://www.mbie.govt.nz/science-and-technology/science-and-innovation/funding-information-and-opportunities/). Integration: `directory_only`. New Zealand science and innovation funding.
- **Japan Science and Technology Agency** — Asia-Pacific; Japan; Research and innovation. [Official portal](https://www.jst.go.jp/EN/). Integration: `directory_only`. JST research and innovation programmes.
- **India Department of Science and Technology** — Asia-Pacific; India; Research and innovation. [Official portal](https://dst.gov.in/callforproposals). Integration: `directory_only`. Government research calls.
- **South African National Research Foundation** — Africa; South Africa; Research and innovation. [Official portal](https://www.nrf.ac.za/funding/). Integration: `directory_only`. National research funding.
- **Nigeria TETFund** — Africa; Nigeria; Education and research. [Official portal](https://tetfund.gov.ng/). Integration: `directory_only`. Tertiary education and research interventions.
- **African Development Bank** — Africa; African member countries; Development finance and programmes. [Official portal](https://www.afdb.org/en/projects-and-operations). Integration: `directory_only`. Projects and operations across African member countries.
- **Green Climate Fund** — Global; Developing countries and eligible entities; Climate finance. [Official portal](https://www.greenclimate.fund/projects). Integration: `directory_only`. Climate programmes through accredited entities.
- **Global Environment Facility** — Global; Eligible GEF countries; Environment and biodiversity. [Official portal](https://www.thegef.org/projects-operations). Integration: `directory_only`. Environmental programmes and projects.
- **Adaptation Fund** — Global; Eligible developing countries; Climate adaptation. [Official portal](https://www.adaptation-fund.org/projects-programmes/). Integration: `directory_only`. Climate adaptation projects.
- **The Global Fund** — Global; Eligible countries and implementers; Health programmes. [Official portal](https://www.theglobalfund.org/en/funding-model/). Integration: `directory_only`. Country-led health funding cycles.
- **Wellcome Trust Funding** — Global; International; call-specific; Health and research. [Official portal](https://wellcome.org/grant-funding). Integration: `directory_only`. Research and health funding calls.
- **Grand Challenges** — Global; International; call-specific; Innovation and research. [Official portal](https://gcgh.grandchallenges.org/). Integration: `directory_only`. Challenge-based research and innovation grants.
- **UN Partner Portal** — Global; Country-specific UN partner calls; UN partnership opportunities. [Official portal](https://www.unpartnerportal.org/landing/opportunities/). Integration: `directory_only`. UN agency partner solicitations; not all are grants.
- **UN Democracy Fund** — Global; Eligible civil society organisations; Civil society grants. [Official portal](https://www.un.org/democracyfund/apply-funding). Integration: `directory_only`. UNDEF project grant calls.
- **World Bank Projects and Operations** — Global; World Bank member countries; Development programmes and financing. [Official portal](https://www.worldbank.org/en/projects-operations). Integration: `directory_only`. Projects, programmes and financing; distinguish grants from procurement.
- **Asian Development Bank** — Asia-Pacific; ADB developing member countries; Development finance and programmes. [Official portal](https://www.adb.org/work-with-us/financing-partnerships). Integration: `directory_only`. Financing and partnership opportunities.
- **Inter-American Development Bank** — Latin America & Caribbean; IDB borrowing member countries; Development finance and programmes. [Official portal](https://www.iadb.org/en/how-we-can-work-together). Integration: `directory_only`. Financing, partnerships and project opportunities.
- **European Bank for Reconstruction and Development** — Europe / Middle East / Central Asia; EBRD economies of operation; Development finance. [Official portal](https://www.ebrd.com/what-we-do/donor-funding.html). Integration: `directory_only`. Donor-funded programmes and financing.
- **German Research Foundation (DFG)** — Europe; Germany and international research partners; Research funding. [Official portal](https://www.dfg.de/en/research_funding). Integration: `directory_only`. Research funding programmes.
- **Germany Federal Funding Database** — Europe; Germany; Government grants. [Official portal](https://www.foerderdatenbank.de/). Integration: `directory_only`. Federal, state and EU funding programmes.
- **French National Research Agency (ANR)** — Europe; France and international partners; Research funding. [Official portal](https://anr.fr/en/call-for-proposals/). Integration: `directory_only`. National and international research calls.
- **France Aides-territoires** — Europe; France; Public grants and support. [Official portal](https://aides-territoires.beta.gouv.fr/). Integration: `directory_only`. Public funding and engineering support for local authorities.
- **Brazil CNPq** — Latin America & Caribbean; Brazil; Research funding. [Official portal](https://www.gov.br/cnpq/pt-br). Integration: `directory_only`. Brazilian science and research calls.
- **Chile ANID** — Latin America & Caribbean; Chile; Research funding. [Official portal](https://anid.cl/concursos/). Integration: `directory_only`. Research and innovation competitions.
- **Mexico CONAHCYT** — Latin America & Caribbean; Mexico; Research and innovation. [Official portal](https://conahcyt.mx/convocatorias/). Integration: `directory_only`. Science, research and innovation calls.
- **Korea National Research Foundation** — Asia-Pacific; South Korea; Research funding. [Official portal](https://www.nrf.re.kr/eng/index). Integration: `directory_only`. Research funding and international cooperation.
- **Singapore National Research Foundation** — Asia-Pacific; Singapore; Research and innovation. [Official portal](https://www.nrf.gov.sg/). Integration: `directory_only`. National research and innovation programmes.
- **Saudi Research Development and Innovation Authority** — Middle East; Saudi Arabia; Research and innovation. [Official portal](https://rdia.gov.sa/). Integration: `directory_only`. National research, development and innovation programmes.

## Next engineering stages

1. Build and test source-specific adapters for directory entries where a documented API or permitted feed exists.
2. Add scheduled source polling with per-source quotas, deterministic idempotency and run-health reporting.
3. Add language and country/territory metadata, then map country-specific eligibility from the official notice.
4. Run independent current-status/deadline reconciliation before any opportunity is promoted beyond unverified.
5. Expand national and subnational coverage iteratively; the initial directory is not exhaustive.
