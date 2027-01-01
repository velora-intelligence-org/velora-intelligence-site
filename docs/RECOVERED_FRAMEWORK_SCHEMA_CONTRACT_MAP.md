# Recovered framework → Velora production schema contract map

**Status:** read-only mapping and acceptance contract; not a migration.  
**Branch:** `integration/recovered-framework-schema-contracts`  
**Parent:** PR #125 head `621b874a0c4f9f3d8d3635f8813d83b2b4c0d736`

## Purpose and boundary

This document maps the recovered framework's normalized concepts to the existing Velora schema. It deliberately does not create a second opportunity store, queue, adapter registry, lifecycle, or verification authority. It is based on repository migrations, existing Edge Function queries and UI selects. The repository's root has no `package.json`; do not assume the recovered package's Node test command is the Velora repository test command.

No production records, credentials, live endpoints, source rights, scheduler settings or database objects are changed by this assessment.

## Canonical production targets

| Concept | Production table / object | Verified contract |
|---|---|---|
| Main multi-sector opportunity | `public.sector_opportunities` | Workspace-scoped imported opportunity inventory; fields observed in importer, UI and preparer include `organization_id`, `created_by`, `sector`, `opportunity_type`, `opportunity_category`, `title`, `buyer_or_counterparty`, `country`, `source_name`, `original_source_name`, `source_url`, `source_reference_id`, `evidence_excerpt`, `evidence_captured_at`, `deadline_at`, `submission_route`, `submission_url`, `eligibility_requirements`, `qualification_requirements`, `published_value`, `published_currency`, `engagement_type`, `work_arrangement`, `eligible_countries`, `compensation_min`, `compensation_max`, `compensation_currency`, `payment_terms`, `next_action`. |
| Legacy opportunity pipeline | `public.opportunities` | Separate legacy table with its own evidence vocabulary. Do not silently map its states onto `sector_opportunities` states. |
| Source rights and coverage | `public.sector_source_registry` | `organization_id`, source identity, `source_type`, `source_url`, `terms_url`, `access_mode`, `rights_status`, `permitted_fields`, `enabled`, `health_status`, `coverage_scope`, `country_codes`, `language_codes`, `refresh_interval_minutes`, `rate_limit_policy`. Rights values include `unreviewed`, `open_data`, `permission_granted`, `licensed`, `manual_only`, `restricted`, `unknown`. |
| Review evidence | `public.sector_opportunity_review_events` | Append-only owner review audit with opportunity/org/actor, event type, prior/new state, evidence URL/note and timestamp. |
| Historical untrusted verification | `public.sector_opportunity_verification_legacy_snapshot` | Immutable historical snapshot; never an active verification source. |
| Individual job application | `public.job_applications` | Separate application record. `source_opportunity_id` references `sector_opportunities(id)`; preserve existing uniqueness and ownership rules. |
| Unified submission case | `public.velora_submission_cases` | Existing unified case model populated from existing application tables. Do not create a parallel submission queue. |
| Execution | Existing `automation_jobs`, claim/report RPCs, action and portal-attempt tables | Preserve existing queue, approval, ownership, lease and uncertain-submission behavior. |

## Explicit mapping rules

| Recovered framework concept | Velora representation | Rule |
|---|---|---|
| Geographic identity (`countryIso3`, UN M49, ISO references) | `sector_opportunities.country`, `eligible_countries`, source registry `country_codes`, country catalog/coverage tables | Keep normalized ISO identifiers in the taxonomy layer. Do not write an ISO-3 or M49 value into `country` without checking the actual production column convention. Source registry `country_codes` are explicitly ISO 3166-1 alpha-2. Preserve unknowns as unknown; never infer applicant eligibility from location. |
| ISIC section | `sector_opportunities.sector` plus taxonomy metadata | 21 ISIC sections are a classification dimension, not replacements for Velora's existing sector-engine keys. A reviewed lookup is required before writing `sector`. |
| Platform family / channel | No confirmed dedicated columns on `sector_opportunities` in the inspected schema | Keep in framework metadata or an explicitly approved structured extension. Do not overload `source_type`, `opportunity_category`, or `sector`. |
| Source identity | `source_name`, `original_source_name`, `source_reference_id`, `source_url` | Preserve original publisher and stable source record reference. Canonicalized URL is a dedupe aid, not proof of identity or rights. |
| Captured source evidence | `evidence_excerpt`, `evidence_captured_at`, source URL | Evidence must describe the observed listing and capture time. Feed metadata alone does not prove the listing is currently open. |
| Deadline | `deadline_at` | Preserve source timezone/precision when parsing; unknown remains null. A future timestamp alone does not establish current openness. |
| Published value | `published_value`, `published_currency` | Populate only when explicitly published; otherwise null. Do not place estimates or calculated contract values here. |
| Commercial engagement | `engagement_type`, `work_arrangement`, `compensation_min/max/currency`, `payment_terms` | Populate only with source-supported values; preserve missing values as null. |
| Application linkage | `job_applications.source_opportunity_id` | Link only to an exact opportunity in the same organization. Existing unique index prevents duplicate application links. |
| Submission state / receipt | `velora_submission_cases` and existing submission-attempt/audit records | Distinguish draft/prepared, handoff, provider acceptance, uncertain outcome and receipt-confirmed states. Do not infer a receipt from a URL, reference string or client assertion. |

## Critical state separation

### Main sector opportunity verification

The current guard migration for `sector_opportunities` enforces:

- Member inserts are reset to `source_verified=false`, `current_status_verification='unverified'`, no status-check timestamp, `eligibility_status='unassessed'`, empty eligible-country list and `status='new'`.
- Ordinary authenticated users cannot update verification fields or source registry rights/activation.
- Trusted service-role verifier/importer paths may write protected fields.
- Owner review RPC can record evidence-backed eligibility/workflow review; it does not set system source or current-status verification.
- A qualified workflow state requires trusted source verification, independently verified open status, owner-reviewed eligibility and a known non-expired deadline.

The subsequent legacy reset snapshots unproven historical flags and resets them; the snapshot is audit history, not current evidence.

### Legacy `public.opportunities` states

The legacy table uses `source_verification_status` values such as `discovered_unverified`, `source_check_required`, `source_verified_active`, `source_verified_closed`, `source_unavailable`, and `conflicting_evidence`. It separately tracks eligibility and deadline states. Do not cast these strings into `sector_opportunities.current_status_verification` without a reviewed conversion table and evidence provenance.

## Adapter and rights boundary

The recovered static adapter registry is a fixture/test utility only. Production ingestion must resolve the exact source identity from `sector_source_registry` and apply current rights and authorization checks before any publisher request. At minimum:

1. Resolve organization, source registry row and stable source identity.
2. Fail closed unless source is enabled, rights status authorizes the specific access mode, and requested fields are within `permitted_fields`.
3. Enforce terms URL, geography/scope, language, refresh interval, rate limits and any separate source-intake authorization.
4. Re-check authorization immediately before network access; a prior scheduler enqueue is not durable permission.
5. Record source run/evidence provenance and keep each imported opportunity unverified until the appropriate trusted verifier runs.
6. Never let importer code rewrite rights, enablement or registry health to grant itself permission.

A reachable public URL or HTTP 200 is not proof of reuse rights, source identity, current availability, eligibility or a valid submission route.

## Contract test acceptance criteria

A production mapper/test suite should be added only after the exact recovered package input interfaces are inspected. The tests must cover:

1. **Tenant isolation:** reject missing organization IDs; application links must resolve within the same organization.
2. **Unknown preservation:** null/unknown country, deadline, value, compensation, eligibility and platform metadata remain unknown; no defaults that imply verified facts.
3. **Taxonomy:** map ISO alpha-2 only to fields that explicitly require it; map ISIC only through a reviewed sector-key table; never equate 21 ISIC sections with 17 sector engines.
4. **Source provenance:** preserve original source name, source URL, stable record ID, evidence excerpt and capture timestamp.
5. **Rights denial:** unreviewed, unknown, manual-only, restricted, disabled, missing, or out-of-scope sources are blocked before publisher network calls.
6. **Revocation race:** rights revoked after enqueue but before execution must block the request.
7. **Field allowlist:** attempts to import fields outside `permitted_fields` fail closed.
8. **Verification guards:** user-supplied `source_verified`, current status, eligibility and eligible countries cannot self-attest.
9. **Status separation:** source provenance, current-open status, applicant eligibility and workflow qualification remain independent.
10. **Duplicate integrity:** same source record in the same organization deduplicates; cross-organization rows never merge.
11. **Application link integrity:** one application per opportunity under the existing unique constraint; no cross-tenant foreign linkage.
12. **Submission integrity:** no transition to submitted without provider receipt evidence; `submission_unknown` blocks blind retry.
13. **Fixture isolation:** recovered synthetic fixtures and simulated receipts cannot be loaded by production functions or count as production evidence.
14. **No side effects:** mapper unit tests make no network calls, database writes, source activation or external submissions.

## Unresolved before executable integration

- Exact production DDL for the full `sector_opportunities`, `sector_source_registry`, `job_applications` and `velora_submission_cases` tables must be reconstructed from the ordered migrations and live schema. This document intentionally lists only fields confirmed in fetched migrations, function queries and UI selects.
- The recovered package's complete source files must be inspected in the current integration worktree before implementing a mapper; archive upload alone does not make its contents part of the Velora repository.
- The exact semantics and allowed enum values for every existing `sector_opportunities` state need a consolidated schema contract.
- Any platform-family/channel persistence requires an explicit schema decision, not an implicit JSON field or overloaded column.

## Decision

**Schema mapping: initial contract documented. Executable production integration: not yet safe.** Next step is an isolated test-only contract package using the exact recovered inputs and production schema fixture, followed by review. No migration, source activation, live ingestion, submission, deployment or merge is authorized or performed by this branch.
