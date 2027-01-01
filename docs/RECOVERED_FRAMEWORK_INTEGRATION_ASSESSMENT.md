# Recovered opportunity framework: integration assessment

**Assessment date:** 2026-12-27  
**Assessment branch:** `integration/recovered-framework-assessment`  
**Repository baseline:** `main` (branch created from the current main head)  
**Scope:** read-only compatibility mapping. No application code, migrations, secrets, deployed functions, production data, or live source settings changed.

## Executive finding

The recovered framework is a useful **isolated, synthetic-only reference implementation**, not a drop-in production module. Its 79 Node tests pass on Node.js 22.16.0. It must not be wired directly into production until the data contracts, rights authority, lifecycle semantics, and submission controls are adapted and independently tested.

The recovered package explicitly declares itself synthetic-only and has no live integrations. Its lifecycle requires every record to carry a synthetic marker; its submission router only permits the simulated route; simulated receipts are never verified. Those are valuable test safeguards, but they make the package unsuitable as the production lifecycle without a separate production boundary.

## Existing Velora application surfaces identified

The current repository is not a Node package at its root: fetching root `package.json` returns 404. It is an existing website plus Supabase Edge Functions and migrations. The current README identifies these relevant production surfaces:

- `sector_opportunities`: existing opportunity records and source/evidence fields.
- `sector_source_registry`: workspace-scoped source metadata, including access mode, rights status, health and enablement.
- Supabase Edge Functions under `supabase/functions/`: source discovery/import, verification, application preparation, browser handoff, payment and other operational boundaries.
- `application-command-centre.html` and related application pages: existing user-facing queues and handoff workflows.
- Supabase migrations and RLS policies: authoritative database contracts and tenant/security boundaries.

The main branch also contains the recent source-rights protections and opportunity-verification migrations. The recovered framework must consume those authoritative controls; it must not introduce a second, less authoritative source registry.

## Component-by-component compatibility

| Recovered component | Current Velora counterpart | Assessment / required adaptation |
|---|---|---|
| `src/taxonomy/countries.js`, `geography.generated.js` | Existing country/territory coverage and opportunity country fields | Candidate reference dataset. Reconcile ISO alpha-2/alpha-3/numeric and UN M49 identifiers against the production schema before importing. Preserve explicit exceptions; do not overwrite existing country values. |
| `src/taxonomy/classifications.js` | Existing 17-sector taxonomy and source/platform metadata | Candidate classification reference. Confirm exact sector IDs and vocabulary first. Its 21 ISIC sections are a classification layer, not a replacement for Velora's 17 sector engines. |
| `src/adapters/registry.js` | `sector_source_registry` and source-rights authorization controls | Do not deploy the in-memory registry as an authority. Production rights and enablement must be read from the protected database/source-intake controls and enforced before every scheduled request. |
| `src/adapters/interface.js` | Existing source-specific Edge Function adapters | Use the interface as a contract/test pattern only. A fixture adapter is not a live connector; each real adapter needs official endpoint, authentication, rights, rate-limit, provenance and failure tests. |
| `src/pipeline.js` | Existing opportunity ingestion, dedupe, classification and preparation functions | Reuse individual pure functions only after mapping fields and semantics. The current production opportunity schema and dedupe keys must remain authoritative. |
| `src/lifecycle.js` | Existing opportunity/application state, submission and receipt evidence | Do not plug in as-is: it requires `synthetic: true` for all records and supports only simulated submission. Design a separate production lifecycle with explicit environment/type separation and evidence-backed receipt verification. |
| `src/demo.js`, `src/fixtures/*` | Test fixtures only | Keep isolated from production imports and all production credentials. |
| `tools/bench_preparation.js` | Existing preparation worker and queue metrics | Useful as a benchmark starting point only. It does not prove 20 or 50 real applications/preparations per minute. Benchmark against production-shaped synthetic data and measure quality, latency, failures and resource use. |

## Blocking incompatibilities and safety requirements

1. **Synthetic-only lifecycle:** `assertSynthetic()` rejects ordinary production records. Do not weaken this guard to make production records pass. Separate synthetic fixtures from production types.
2. **In-memory source authority:** `isSourceEnabled()` reads a static JavaScript list. It cannot supersede the protected source registry, source-intake authorization, or current rights checks in Supabase.
3. **Simulated-only submission:** `routeSubmission()` blocks every non-simulated route. Keep that behavior in the fixture package. Production submission must use existing approved routes and the platform's explicit authorization and human-action constraints.
4. **Schema mismatch:** the recovered package uses camelCase fields such as `sourceUrl`, `countryIso3`, `isicSection`, `platformFamily`, and `channel`; Velora stores snake_case database columns and existing sector/application identifiers. Add explicit, validated mappers rather than changing production tables to fit the prototype.
5. **Verification semantics:** the prototype deliberately does not claim an opportunity is open merely because a URL exists or a deadline has not passed. Preserve the production distinction between source provenance, current-status verification, eligibility verification, and submission evidence.
6. **Rights are source-specific:** the recovered inventory records several unresolved or blocked sources. Documentation or a public endpoint does not grant commercial reuse rights. Do not enable a source based only on this package's static list.
7. **No automatic retry after uncertain submission:** preserve the existing no-blind-retry rule and reconcile with provider evidence before any retry.
8. **Human-only legal/commercial actions:** contracts, spending, legal declarations, signatures, identity checks, fees and platform-required human steps remain outside autonomous submission.

## Test evidence

Re-ran the recovered package from the GitHub-verified extraction:

- Runtime: Node.js v22.16.0
- Command: `npm test`
- Result: **79 passed, 0 failed**
- The tests cover taxonomy consistency, source-rights blocking in the fixture registry, adapter pagination/retry behavior, synthetic lifecycle transitions, simulated receipts, duplicate prevention and preparation gaps.

These are package-local tests. They do **not** validate Supabase schema compatibility, RLS, deployed Edge Functions, provider terms, live endpoints, real submission, or production readiness.

## Recommended integration sequence

1. Freeze the recovered archive and keep its 79 tests as a standalone regression suite.
2. Produce explicit read-only schema mappings for the production source registry, opportunity records, applications, verification evidence and submission receipts.
3. Add a production adapter boundary that calls the existing protected rights checks; fail closed if source identity, rights, scope, or authorization is missing.
4. Add pure, side-effect-free mappers and contract tests for production rows without importing the synthetic lifecycle into production.
5. Add isolated PostgreSQL/RLS tests and Edge Function tests for each mapped path. Include revocation between scheduling and execution, cross-tenant isolation, stale source status, duplicates and uncertain submissions.
6. Only then propose a small integration PR. Keep all source activation, live ingestion, external submission, migrations and deployment behind their existing approvals.

## Current decision

**Integration status: NOT READY FOR PRODUCTION.**  
**Safe next implementation:** schema mapping and contract tests only, on a separate branch.  
**Not authorized or performed:** source activation, live API calls, production SQL, Edge Function deployment, application submission, PR merge, or production deployment.
