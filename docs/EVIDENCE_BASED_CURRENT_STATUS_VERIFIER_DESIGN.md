# Evidence-Based Current-Status Verifier — Design Contract

## Purpose

Add a separate, source-specific verifier for the *current availability* of opportunities stored in `public.sector_opportunities`. It must not redefine or overwrite the existing `source_verified` provenance flag.

The existing general verifier establishes only that an approved publisher URL is reachable and its bounded response contains the stored title. That is source-page evidence, not proof that a listing is open, has a valid deadline, accepts applicants from a particular country, or is commercially legitimate.

## Existing data contract

The current schema already has:
- `source_verified`: publisher/source provenance and title-match check.
- `current_status_verification`: `verified_open`, `verified_not_open`, or `unverified`.
- `current_status_checked_at`: timestamp for the status decision.
- `deadline_at`, `source_name`, `source_url`, `source_record_id`, `source_reference_id`, `title`, and `match_explanation`.

Keep the three status states distinct. Never infer open status from HTTP 200/206, a title match, feed presence, a future deadline by itself, or a generic page phrase.

## Decision contract

A source adapter may return one of three outcomes:

1. `verified_open`: the original publisher provides an unambiguous, record-specific active/open/accepting-submissions state, the record identity matches the stored opportunity, and any published closing deadline is parseable and in the future. If the source provides no deadline, an explicit active state may still be recorded, but the missing deadline must remain null and be surfaced for review.
2. `verified_not_open`: the original publisher provides an unambiguous, record-specific terminal state (for example closed, cancelled, withdrawn, awarded, terminated, completed, or expired), or a publisher-provided closing deadline is unambiguously in the past and belongs to the matched record.
3. `unverified`: every ambiguous, missing, conflicting, stale, inaccessible, malformed, redirected, unrecognized, or identity-mismatched result. This includes generic listing pages and aggregator feeds that do not prove the individual record's state.

A source's localized status vocabulary must be explicitly mapped and tested. Unknown vocabulary must resolve to `unverified`, never to open or closed.

## Adapter boundary

- Use an explicit allowlist keyed by exact registered source identity and approved publisher host. Do not infer adapters from fuzzy source-name substring matching.
- Each adapter must document its publisher endpoint, record identifier, title/identity matching rule, status fields or authoritative page evidence, localized status mappings, deadline semantics/time zone, and known limitations.
- Prefer official structured APIs or official publisher datasets with record-level status. HTML parsing is a source-specific fallback, not a generic keyword classifier.
- Block redirects and credential-bearing/non-HTTPS URLs unless a separately reviewed adapter explicitly supports a safe canonical destination.
- Bound response bytes, request duration, concurrency, and per-run record count. Do not execute scripts or follow arbitrary links.
- Do not scrape behind authentication, bypass access controls, or submit forms.

## Persistence and audit

- Persist a structured status evidence object under `match_explanation.current_status_verification` containing adapter/version, checked timestamp, publisher host, record identifier match, normalized publisher status, raw status label, published deadline/time zone when available, response metadata, decision, and a concise reason.
- Update `current_status_verification` and `current_status_checked_at` only from an adapter's explicit decision. Keep `source_verified` independent.
- Do not erase an existing deadline when a fresh source response omits it; do not preserve a stale deadline as if it were newly confirmed. Record the distinction in evidence and leave the stored deadline unchanged unless the adapter has an authoritative replacement/withdrawal rule.
- Use compare-and-set update conditions on opportunity ID, organization, source identity, record ID, and the version/snapshot fields read before the network request. If the record changed while checking, discard the result and report a conflict.
- A failed or inconclusive check must not downgrade a valid status silently; mark the check outcome as inconclusive in evidence and require the status freshness policy to expire naturally. Never refresh `current_status_checked_at` for an inconclusive decision.
- Keep eligibility, counterparty identity, commercial legitimacy, application permission, and submission-route verification as separate gates.

## Queue and automation safety

- Existing preparation/requeue gates may release work only for `source_verified = true`, `current_status_verification = 'verified_open'`, and a fresh status timestamp. Preserve the existing freshness limit unless a reviewed policy change is proposed.
- Do not bulk-reset deferred jobs. Let the existing guarded requeue function release only individually verified records.
- The verifier performs reads and evidence/status writes only. It must not prepare applications, send email, submit bids/applications, accept terms, or spend money.
- Start with a small canary batch and inspect evidence before enabling any recurring schedule. No production migration, deployment, cron change, or external action is part of this design document.

## Required tests before implementation can be considered

- Explicit open status + matching record + future deadline => `verified_open`.
- Explicit open status + matching record + absent deadline => open only if the publisher's semantics explicitly support it; deadline remains null and review is flagged.
- Explicit terminal status (including supported French/localized labels) => `verified_not_open`.
- Past publisher deadline for the matched record => `verified_not_open`.
- HTTP 200 with title match but no record-level status => `unverified`.
- HTTP 404/410, redirect, timeout, 429/5xx, malformed payload, unknown status, conflicting status fields, title/reference mismatch, stale data, or unsupported source => `unverified`.
- Future deadline without explicit open/accepting state => `unverified`.
- Record changed during network request => no status write.
- Inconclusive checks do not refresh status freshness or erase prior evidence.
- Cross-organization record IDs cannot be updated; anon/authenticated cannot execute privileged persistence RPCs.
- Repeated runs are idempotent and bounded; one failing source cannot block other adapters.

## Implementation sequencing

1. Reconcile and merge the separate CanadaBuys tri-state fix only after its independent review and branch protections pass.
2. Build one adapter at a time, starting with a publisher that exposes stable record IDs and explicit status fields; do not claim broad coverage until each adapter has source-specific fixtures and live canary evidence.
3. Add local migration/function tests using a disposable database seeded with the real baseline schema. The previously inspected empty Supabase test project is not a valid target for application migrations.
4. Run unit, source-contract, database/RLS, concurrency, and canary tests; request independent security review.
5. Only after all release gates pass, consider production deployment and a low-volume schedule. No production state change is authorized by this design document.

## Current audit finding

The existing `velora-sector-opportunity-source-verifier` writes `source_verified` after approved-host HTTP success and title match. It does not write `current_status_verification` or `current_status_checked_at`. The CanadaBuys official CSV reconciler is a separate source-specific writer. Other source adapters must not be added by extending the reachability verifier's generic page-text heuristic.


## Alternative first-adapter candidate assessment — UK Find a Tender OCDS API

**Candidate for a read-only prototype: UK Find a Tender (FTS) OCDS Release Package API.** Unlike the unresolved Grants.gov Search2 example, the UK government documents a public API that returns notices in OCDS JSON and supports filtering by publication date, procurement stage, notice or procurement-process identifier (OCID). The official government documentation says the data is mapped to OCDS 1.1.5. The OCDS standard defines `tender.status` as the current status of a tender process, with explicit values including `active`, `cancelled`, `unsuccessful`, `complete`, and `withdrawn`.

Official references:
- UK Government Open Contracting page and API endpoint: https://www.gov.uk/government/publications/open-contracting
- FTS release package API: https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages
- OCDS tender status codelist: https://standard.open-contracting.org/latest/en/schema/codelists/

### Why this is a stronger candidate, but not yet approved

- The API is a publisher-provided public endpoint, not a generic HTML page or aggregator.
- OCDS exposes a process-level `ocid` and release identifiers; the UK government documents that release IDs are unique within a procurement process.
- The standard defines record-level `tender.status` semantics, including active and terminal values.
- The API returns release packages, which may contain a history of notices and amendments. A single release's `tag` (planning/tender/award/contract) is not itself a current availability status. The adapter must reconstruct the latest authoritative state for the exact OCID and preserve cancellation/withdrawal/termination amendments. Do not mark open merely because a release is tagged `tender`, because `tenderPeriod.endDate` is in the future, or because an old release once said active.
- The government API page documents filters by procurement stage and OCID but does not, by itself, prove the exact response shape, complete history retrieval, ordering, or current-state aggregation behavior needed by this adapter.

### Proposed mapping, pending validation

- `tender.status=active` may map to `verified_open` only when the API's latest complete process state is confirmed for the exact OCID, the publisher's notice identity/title matches, the release history is complete through a fresh update watermark, and the tender period is not explicitly closed/expired by authoritative current data.
- `cancelled`, `unsuccessful`, `complete`, or `withdrawn` may map to `verified_not_open` only when confirmed as the latest process-level tender status for that OCID.
- Missing status, conflicting releases, incomplete pagination/history, unknown status, stale data, malformed dates, or an ambiguous process link remain `unverified`.
- Procurement stage, notice type, award status, contract status, and tender status must not be conflated. A contract's `active` status does not mean a tender is open; an award's `active` status does not mean suppliers can still bid.
- Applicant/bidder eligibility, foreign supplier access, registration requirements, and submission route remain separate gates.

### Validation required before implementation

1. Capture a small set of real public FTS release-package responses for known active, cancelled/withdrawn, completed, and amended procurement processes.
2. Confirm stable OCID and release IDs, exact response fields, API pagination/cursor behavior, update filters, and whether all releases for a process can be retrieved.
3. Reconstruct process state using publisher release history and validate that later cancellation/amendment notices supersede earlier active states.
4. Cross-check the resulting state against the official FTS notice page for each fixture.
5. Build fixtures for missing/unknown status, conflicting order, duplicate releases, pagination gaps, and stale update windows.
6. Keep the first prototype read-only. Do not write production status, release queues, or create a recurring schedule until fixtures, independent review, and a bounded canary pass.

**Current decision:** UK FTS OCDS is the preferred alternative to investigate next, not an approved adapter. Grants.gov remains unapproved pending proof of its exact-number lookup and closed/archived query behavior.

## First adapter candidate assessment — Grants.gov

**Preferred first implementation candidate: Grants.gov public Search2 API.** This is a stronger candidate than TED or the World Bank dataset for a two-sided open/closed status adapter because the official Grants.gov API documents a record-level `oppStatus` field and the official publisher defines its values:

- `posted`: announced funding opportunity currently open and accepting applications.
- `forecasted`: planned opportunity, not yet an official funding opportunity announcement; do not treat as open.
- `closed`: due date passed and applications are no longer accepted.
- `archived`: historical record of a closed opportunity.

Official references:
- Grants.gov Search2 API, including public unauthenticated endpoint and response fields: https://grants.gov/api/common/search2
- Grants.gov explanation of status semantics: https://grants.gov/help/search-grants/search-grants-tab

### Existing Velora integration

The existing `velora-scheduled-grantsgov-discovery` already calls the official public Search2 endpoint, stores the Grants.gov numeric `id` in `source_record_id`, and records `oppStatus` in `match_explanation.source_status`. It currently requests only `forecasted|posted`, intentionally imports only those two states, and does not set `current_status_verification` or `current_status_checked_at`.

The existing `velora-grantsgov-detail-enrichment` fetches the official `fetchOpportunity` detail endpoint, enriches applicant-type/eligibility evidence, but deliberately leaves `source_verified=false` and does not make a current-status decision.

### Adapter mapping and safeguards

- `posted` may map to `verified_open` only after a fresh official Search2 response for the same opportunity ID is confirmed, the returned title and opportunity number match the stored record, and the response is not stale. Store the publisher's exact status and close-date text; a missing close date remains missing and must be flagged.
- `closed` and `archived` may map to `verified_not_open` after the same identity and freshness checks.
- `forecasted` maps to `unverified` for application availability (it is a planned opportunity, not an open FOA). It may remain visible as a forecast lead.
- Missing, unknown, conflicting, or unrecognized statuses map to `unverified`.
- Do not infer posted/open from a future close date alone.
- The official Search2 documentation lists `oppNum` as a request parameter and shows result fields for opportunity number, numeric ID, title, and `oppStatus`. The official `fetchOpportunity` detail API accepts the numeric ID and returns `opportunityNumber`, but its documented sample response does not expose `oppStatus`.
- **Lookup behavior is not yet proven.** The Search2 documentation's sample request supplies `oppNum`, but its sample response echoes an empty `searchParams.oppNum` and shows a sample hit whose `number` differs from the requested sample number. The documentation also does not establish that a single request using `oppStatuses:"posted|forecasted|closed|archived"` reliably returns all four states. Treat both exact-number filtering and all-status retrieval as unresolved until confirmed against the live public API with controlled test records or publisher-confirmed fixtures.
- For existing records, the proposed bridge is to use stored numeric `source_record_id` with `fetchOpportunity` to obtain the publisher's `opportunityNumber`, then query Search2 and require an exact returned numeric ID, opportunity number, and normalized title match. This is only a candidate method, not an approved implementation, until exact-number filtering and status coverage are empirically verified. Zero, multiple, conflicting, or malformed matches remain `unverified`.
- For new imports, persist the official opportunity number in the existing `source_reference_id` column as well as the numeric ID in `source_record_id`. The current importer stores the number only in evidence text; detail enrichment obtains it from `fetchOpportunity` but also currently stores it only in evidence. Do not parse identity out of free-text evidence as the primary lookup path.
- Do not use title-only search as identity proof. If the Search2 exact-number behavior cannot be demonstrated, do not ship this adapter; choose a publisher-supported identity endpoint or another source with a documented and testable record-level status lookup.
- Keep applicant eligibility separate: Grants.gov status does not establish that a Nigerian or other non-US applicant is eligible.
- Keep the adapter read-only with respect to external actions; it must not create or submit grant applications.

### Public documentation validation — lookup remains unproven

The current official Search2 documentation was re-inspected on 2026-12-25. It provides a sample request containing both `keyword` and `oppNum`, but the paired sample response reports an empty `searchParams.oppNum` and returns a hit whose `number` differs from the requested sample opportunity number. This is not evidence that the exact-number filter was applied. The same sample response includes `oppStatusOptions` counts for all four statuses, but its actual `oppHits` sample contains only a posted record; it does not demonstrate retrieval of closed or archived records through a combined status filter. The public API landing page also describes Search2 as returning open Opportunity Packages. These documentation examples are insufficient to approve the proposed two-sided status adapter.

Consequently:
- Do not treat `oppNum` as an exact identity lookup until a live request/response pair demonstrates that the returned opportunity number equals the requested value, including negative/nonexistent-number tests.
- Do not assume `oppStatuses:"posted|forecasted|closed|archived"` returns all four states. Validate each status separately and in combinations, and compare with the publisher UI or an authoritative controlled fixture.
- Do not build a production status writer from the present documentation alone. The Grants.gov adapter remains a candidate only; if live behavior cannot be independently demonstrated, reject it and select a source with a testable record-level status endpoint.
- Any API validation must be read-only, bounded, unauthenticated only where officially documented, and must not mutate Velora records or submit applications.

### Why not TED or World Bank first?

The inspected TED importer requests publication number, notice type, title and tender deadline, but not a documented current application-status field. A future TED deadline alone is insufficient to mark a notice open. The official World Bank Procurement Notice dataset documents notice ID, notice type, publication date and deadline date, but its published dataset field list does not expose a clearly documented open/closed status field. The World Bank endpoint may be useful for deadline-based terminal-state evidence only after exact record and deadline semantics are validated; it is not the first choice for a full open/closed adapter.

**Selection remains provisional until the Grants.gov record-lookup method, response freshness, identity matching, and API status behavior are covered by fixtures and a read-only canary.** No production integration or API call was made as part of this assessment.

### Secondary API candidate assessment — Simpler.Grants.gov

The official Simpler.Grants.gov API documentation describes a separate opportunity-search API that exposes `opportunity_id` (UUID), `opportunity_number`, `opportunity_title`, and `opportunity_status`, with status filters for `forecasted`, `posted`, `closed`, and `archived`. It also documents a UUID-addressed detail endpoint, `GET /v1/opportunities/{opportunity_id}`.

This is a possible alternative status source if the Grants.gov Search2 lookup ambiguity cannot be resolved. It is not yet approved as an adapter:
- The documented requests require an `X-API-Key`; key issuance, terms, quotas, and any cost implications must be confirmed before use. Do not assume public unauthenticated access.
- Search results are documented as hourly cached and capped at 10,000 opportunities; freshness and completeness must be acceptable for the intended status-check use.
- Existing Velora records use the legacy Grants.gov numeric ID and opportunity number, not the Simpler.Grants.gov UUID. A publisher-supported, exact crosswalk between these identifiers must be demonstrated; title-only matching is not sufficient.
- Confirm the detail endpoint returns the same status and identity fields as search, and test record-level updates, deleted/withdrawn behavior, freshness metadata, pagination, rate limits, and error handling.
- Keep all four status meanings and applicant eligibility separate; a `posted` US federal grant does not establish eligibility for a Nigerian applicant.

Official documentation: https://wiki.simpler.grants.gov/product/api/search-opportunities

**Decision:** retain Grants.gov Search2 as the existing discovery feed, but do not implement a current-status adapter against either API until one exact, stable identity path and the freshness/status semantics have been proven with controlled fixtures or read-only tests.

### Follow-up source-contract check — 2026-12-25

The official UK Government Open Contracting page confirms that Find a Tender's public OCDS output is mapped to OCDS 1.1.5, that the release-package API can be filtered by publication date, procurement stage, notice or procurement-process OCID, and that release IDs are unique within an OCID. The official FTS notice guidance also distinguishes lifecycle notice types: UK4 tender notices, UK12/UK16 tender-cancellation notices, and UK10/UK11 post-contract amendment/termination notices. These notice types must be retained as evidence; a generic OCDS release tag is not enough to decide availability.

The OCDS standard's tender-status codelist defines tender.status as the current status of the tender process and includes active, cancelled, unsuccessful, complete, and withdrawn. This supports the proposed field semantics, but it does not prove that a live FTS response for every notice family populates the field consistently or that a response is complete and current.

**Live-response validation attempted but not completed in this environment.** The public release-package URL and its API documentation URL could not be retrieved by the web reader; a direct read-only HTTP request from the audit runtime failed at DNS resolution before an HTTP response was received. Therefore no live JSON response, real OCID, pagination link, current compiledRelease, or notice-page cross-check was captured in this run. This is an environment/access limitation, not evidence that the FTS service is down or that the endpoint is invalid.

A secondary API catalogue describes a process record endpoint at /api/1.0/ocdsRecordPackages/{ocid} and reports a compiled current view plus release history. Because this endpoint contract was not independently retrieved from an official FTS documentation page or live response during this audit, treat those response-shape details as unverified until confirmed. Do not build against that assumption.

**Decision remains: candidate only; no adapter approval.** The next validation must obtain, through a working read-only network path, at least one actual release package and one process-level record response; verify ocid, release id/date/tag, tender.status, notice type, deadline semantics, all continuation links, and the process's latest amendments; then cross-check the official notice page. Fixtures must include active, cancellation, completion, and post-award/contract amendments. Until that evidence exists, no FTS production status writes, queue release, schedule, migration, or submission is permitted.
## Additional UK publisher candidate — Contracts Finder OCDS API

**Contracts Finder is a separate UK public procurement source and a potentially more testable alternative to Find a Tender.** The UK Government Open Contracting page documents an OCDS search API filtered by publication date and procurement stage, a process-level record endpoint keyed by OCID, and a release endpoint keyed by notice ID. It also states that Contracts Finder's OCDS output is based on OCDS 1.0 with selected 1.1 enhancements; do not assume it has the same schema or behavior as Find a Tender's OCDS 1.1.5 feed.

Official endpoints documented by GOV.UK:
- Search: https://www.contractsfinder.service.gov.uk/Published/Notices/OCDS/Search
- Process record: https://www.contractsfinder.service.gov.uk/Published/Notice/records/{OCID}.json
- Individual release: https://www.contractsfinder.service.gov.uk/Published/Notice/releases/{NoticeId}.json
- Daily CSV: https://www.contractsfinder.service.gov.uk/harvester/Notices/Data/CSV/{year}/{month}/{day}

The official Contracts Finder OCDS implementation guide documents page-based search with a maximum page size of 100 and `page` selection, and distinguishes search results from process record and individual release endpoints. A National Data Library preview for a Contracts Finder OCDS dataset includes a concrete published row with an OCID, release ID/date, tender title, `tender.status=complete`, tender end date, and award information. This is useful schema evidence for a terminal/awarded procurement example, but it is a dated 2026-01-31 data preview and does not establish current API freshness or prove an open tender example.

### What this does and does not prove

- The process-level record endpoint and release endpoint are officially documented; this is a clearer identity/history retrieval design than relying on a search result alone.
- The public dataset preview demonstrates that a published Contracts Finder OCDS record can carry `tender.status=complete` and distinct award status. Do not confuse an award's status with tender availability.
- Contracts Finder's schema profile differs from Find a Tender's; adapter fixtures must be source-specific.
- The API help pages and example process/release JSON endpoints could not be fetched by the web reader in this audit. No live API response, fresh active record, full process release history, pagination response, or official notice-page cross-check was captured. Treat endpoint behavior and current freshness as unverified until tested through a working read-only HTTP path.
- The documented daily CSV and data.gov.uk previews can support a reproducible fixture source, but must not be used as proof of current availability without a fresh record-level check.

### Proposed validation sequence

1. Fetch one real Contracts Finder search page using the official documented parameters and record its pagination metadata.
2. Select a returned OCID, then fetch the official process record endpoint and verify its release history, ordering, and completeness.
3. Fetch one individual release by NoticeId and cross-check identity/title/date against the official notice page.
4. Capture separate fixtures for a currently active tender, an awarded/completed tender, a cancelled/withdrawn procurement, and an amended process; verify which fields change and whether later releases supersede earlier states.
5. Confirm whether the `tender.status` field is consistently populated and process-level in the record response, and establish an acceptable freshness/update watermark.
6. Only after the live fixtures and identity semantics pass may Contracts Finder be proposed as the first adapter. Keep it read-only until independent review and bounded canary evidence.

**Current decision:** Contracts Finder is now the preferred UK candidate for the next live validation attempt because its official documentation explicitly separates search, process record, and individual release endpoints. It is not an approved adapter. Find a Tender remains a separate candidate. No runtime implementation, production write, migration, cron, queue release, or submission is authorized by this assessment.
### Contracts Finder status-mapping detail from official implementation guide

The official Contracts Finder OCDS implementation guide provides an explicit mapping table between Contracts Finder notice types/statuses and OCDS fields. This materially narrows the adapter contract and prevents a simplistic mapping from being shipped:

- **Opportunity / Open:** release tag `tender`, `tender.status=active`. This is the clearest candidate for `verified_open`, but only after confirming the process record is current, exact identity matches, and no later closure/award release supersedes it.
- **Opportunity / Closed:** release tag `tenderUpdate`, with `tender.status=active`, where the release date is after `tenderPeriod.endDate`. Therefore `tender.status=active` alone is not sufficient to declare open; the latest release tag and deadline relationship are material evidence.
- **Opportunity / Awarded:** release tag `award`, `tender.status=complete`, and `awards[].status=active`. This is terminal for bid intake (`verified_not_open`), not an open opportunity. Award status must not be read as tender availability.
- **Future Opportunity / Open:** release tag `planning`, `tender.status=planned`. This is an early notice, not an invitation for bid applications; keep it as a forecast/lead and do not release an application-preparation queue.
- **Future Opportunity / Withdrawn:** release tag `planning`, `tender.status=cancelled`; this is not open.
- **Early Engagement / Open:** release tag `planning`, `tender.status=planned`. It may invite dialogue, but is not necessarily a bid application route; classify separately from an open opportunity.

The same guide defines Contracts Finder's own user-facing statuses: Open, Closed and Awarded, and explains that Closed on a future opportunity has a different meaning from Closed on an opportunity. The adapter must therefore retain the original notice type and not apply one universal status mapping across notice classes.

Official source: CCS, Guide to Open Contracting Data Standard Implementation on Contracts Finder, version 2.1, especially the API interface and Appendix B status mapping: https://assets.publishing.service.gov.uk/government/uploads/system/uploads/attachment_data/file/880060/Guide-to-Open-Contracting-Data-Standard-implementation-on-Contracts-Finder-V.2.1.pdf

**API retrieval nuance:** the guide describes the search endpoint as a GET endpoint, gives `publishedFrom`, `publishedTo`, `stages`, `orderBy`, `order`, `size` (maximum 100), and `page` parameters, and shows a response with `hitsCount`, `maxPage`, and `Releases[]`. It separately documents process-record retrieval by OCID and release retrieval by notice/release ID. Confirm the deployed service's actual HTTP parameter/body behavior and response envelope with live requests before coding; the guide's example request representation should not be treated as proof of the live transport contract.

**Decision refinement:** Contracts Finder now has official documented status mappings that are stronger than a generic OCDS codelist alone. It remains unapproved because no live response was captured in this audit. A first adapter must reconstruct the latest process state and use notice type + latest release tag + mapped tender status + relevant end-date semantics; unknown or conflicting combinations remain `unverified`. Forecast and early-engagement notices must never be promoted to bid-ready open opportunities.
## UK procurement regime split — material source-routing constraint (2026-12-25)

Current Cabinet Office guidance, updated 15 December 2026, identifies Find a Tender as the Central Digital Platform (CDP) under the Procurement Act 2023. It says procurement notices under the Act are published in one place on the CDP, which supports public viewing of notices and procurement data; supplier core organisational information is not freely accessible and is shared only with contracting authorities chosen by the supplier. The guidance also documents process identifiers linking notices through the procurement lifecycle, with exceptions for transitions to direct award and open frameworks.

Official current guidance: https://www.gov.uk/government/publications/procurement-act-2023-guidance-documents-procure-phase/guidance-central-digital-platform-and-publication-of-information-html

Government e-learning guidance states that Contracts Finder is no longer used to publish notices under the Procurement Act 2023 regime, but remains available during the transition for procurements commenced under previous regimes. Therefore:

- Route new Procurement Act 2023 regime notices to the CDP / Find a Tender source integration, not to Contracts Finder.
- Keep Contracts Finder as a legacy/transition source only, and preserve the procurement regime and commencement date when known.
- Do not interpret absence from Contracts Finder as evidence that a procurement is closed or does not exist.
- Do not assume that all supplier qualification/core information on the CDP is public or scrapeable; access is controlled and supplier data is shared selectively.
- Do not conflate the public notice API with supplier registration, qualification, eligibility, or bid submission permissions.

Official e-learning guidance: https://www.gov.uk/government/publications/the-official-procurement-act-2023-e-learning/module-2-transparency

### Contracts Finder API documentation nuance

The Crown Commercial Service Contracts Finder OCDS guide (version 2.0/2.1) confirms public GET endpoints for search, process records and individual releases. It describes search parameters publishedFrom, publishedTo, stages, orderBy, order, size (maximum 100), and page; the example response contains hitsCount, maxPage, and releases. The guide's search example, however, presents a JSON request body despite labelling the endpoint GET. The live endpoint could not be retrieved by the web reader during this audit. The actual deployed transport contract (query parameters versus body, response casing/envelope, pagination behavior) must therefore be proven with a real successful GET before coding. Do not invent request semantics from the example alone.

Official guide: https://assets.publishing.service.gov.uk/government/uploads/system/uploads/attachment_data/file/880060/Guide-to-Open-Contracting-Data-Standard-implementation-on-Contracts-Finder-V.2.1.pdf

### Revised UK source decision

Contracts Finder remains a candidate only for legacy/transition procurement records. It is not the default source for current Procurement Act 2023 notices. The CDP / Find a Tender is the priority source family for current regime public notices, subject to separate live API validation and a documented record-level status contract. Neither integration is approved yet. No runtime code, production write, migration, cron, queue release, or submission is authorized.

## Central Digital Platform (Find a Tender) source-contract findings — 2026-12-25

The current Cabinet Office guidance (updated 15 December 2026) confirms:
- Find a Tender is the Central Digital Platform under the Procurement Act 2023.
- Public procurement notices and related public procurement data can be viewed by anyone; supplier core organisational information is selectively shared with contracting authorities and is not freely accessible.
- The platform publishes procurement data in OCDS format and allocates a procurement identifier on the first notice. Subsequent notices in the process must reuse it, linking the commercial lifecycle.
- Switching from a competitive process to direct award creates a new procurement identifier; the transparency notice links back to the original procurement. Open frameworks and call-offs also have distinct identifiers and relationships.
- Welsh devolved procurement has separate publication/information differences and must not be assumed to follow the same rules in every case.

Official source: https://www.gov.uk/government/publications/procurement-act-2023-guidance-documents-procure-phase/guidance-central-digital-platform-and-publication-of-information-html

The official GOV.UK Open Contracting page confirms Find a Tender publishes OCDS 1.1.5 through the public release-package API at https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages, with filters for publication date, procurement stage, notice or procurement process (OCID). It states release IDs are unique within a procurement process. This is enough to establish the documented public API family and stable process identity concept, but not enough to approve a status adapter.

Official source: https://www.gov.uk/government/publications/open-contracting

### Procurement notice lifecycle and status mapping safeguards

The OCDS codelist distinguishes release tags such as planning, planningUpdate, tender, tenderAmendment, tenderUpdate, tenderCancellation and award. These tags describe the type/stage of a release; they are not interchangeable with tender status. The standard separately defines tender.status as the current status of the tender process: planning, planned, active, cancelled, unsuccessful, complete or withdrawn.

Official codelist: https://standard.open-contracting.org/latest/en/schema/codelists/

The Find a Tender notice guidance identifies distinct UK notice families and their allowed sequences, including UK2/UK3 planning, UK4 tender, UK6 award, UK7 contract details, UK10 contract change, UK11 contract termination and UK12 procurement termination. A cancellation/termination notice can alter the process lifecycle; a contract change/termination notice is not evidence that the original tender is open. Preserve notice type, release tag, tender status, tender period and linked procurement identifiers as separate evidence.

Official notice guidance: https://www-tpp.find-tender.service.gov.uk/Notice/Attachment/A-1344

### Identity and lifecycle graph requirements

- The primary key is the exact FTS procurement OCID, not title, buyer name, or a supplier identifier.
- Store each FTS release ID and publication/update date separately; preserve release history and do not overwrite it with only the latest notice.
- Follow explicit links between the original procurement and a new direct-award process. Do not silently merge both OCIDs or treat the new direct award as an open competitive opportunity.
- Model framework OCID, individual framework OCID and call-off procurement OCID as linked but distinct processes.
- Keep Welsh devolved procurement regime metadata where present; route to its applicable publication guidance rather than assuming identical notice coverage.
- A notice type/tag alone is insufficient. A current-state decision requires the latest complete authoritative process state for the exact OCID, correct release ordering, identity match, and valid tender-period semantics.
- tender.status=active may be a candidate for open only if the current authoritative process state confirms an active competitive tender and the tender period is still accepting submissions. It must not promote a planned/early-engagement process or a process superseded by cancellation, termination, award or other terminal event.
- cancelled, unsuccessful, complete, or withdrawn can be terminal only when confirmed as the latest applicable process status; unknown or conflicting status remains unverified.
- Lot-level states must be considered. An aggregate tender status can coexist with already awarded lots; only eligible active lots should be treated as open, and lot identity must be preserved.
- Supplier core information access is controlled. Public notice access does not grant access to private supplier records, registration, qualification, or bid submission APIs.

### API validation status

The official GOV.UK page documents the public OCDS release-package endpoint and filters, but the actual API endpoint could not be fetched by the web reader in this audit. A third-party API catalogue describes cursor pagination (links.next), an OCID/notice-ID release-package lookup, and a record-package endpoint with a compiled current view; this is secondary documentation, not an official contract. Do not implement based on those unverified details. Obtain an actual successful read-only response and corroborate its exact fields, request parameters, pagination, history completeness, freshness and error behavior before coding.

The endpoint was attempted directly at https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages and returned an access error from the audit reader, not a usable HTTP payload. This does not establish that the service itself is unavailable.

### Revised UK adapter decision

Find a Tender / CDP is the priority public source family for Procurement Act 2023 notices. Contracts Finder remains a separate legacy/transition source and must not be used as the only source for new-regime procurements. Neither adapter is approved until live public records, complete process history, notice lifecycle mappings, pagination, freshness and lot-level semantics are validated. No runtime code, production write, migration, cron, queue release, or submission is authorized.
## Find a Tender public API validation — follow-up attempt (2026-12-25)

Official GOV.UK Open Contracting documentation confirms the public OCDS release-package endpoint is `GET https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages`, with filters for publication date, procurement stage, notice or procurement process (OCID). It confirms OCDS 1.1.5 mapping and that release IDs are unique within an OCID.

Official source: https://www.gov.uk/government/publications/open-contracting

A bounded read-only request to `https://www.find-tender.service.gov.uk/api/1.0/ocdsReleasePackages?limit=2` was attempted during this audit. The web retrieval layer returned an access error and did not provide an HTTP status, response headers, JSON body, release examples or pagination links. This is an audit-tool access limitation only; it is not evidence that the Find a Tender service is down.

The general OCDS hosting guidance describes release/record packages, top-level `links.next`/`links.prev` pagination and cursor/since patterns as recommended API design patterns. These are standard recommendations, not verified Find a Tender implementation details. Do not assume that the current FTS endpoint uses a particular cursor parameter, that record-package endpoints are live, or that a compiled record is complete until verified from official live responses.

Official OCDS guidance: https://standard.open-contracting.org/latest/en/guidance/build/hosting/

The current Cabinet Office guidance (updated 15 December 2026) adds important policy constraints: public notices and related public procurement data are viewable by anyone, but supplier core organisational information is selectively shared with contracting authorities and is not freely accessible. Wales has publication and supplier-information differences requiring devolved Welsh guidance. The platform's unique identifiers link procurements, parties and contracts; direct-award transitions, open frameworks, framework call-offs and dynamic-market awards use related but distinct identifiers.

Official source: https://www.gov.uk/government/publications/procurement-act-2023-guidance-documents-procure-phase/guidance-central-digital-platform-and-publication-of-information-html

### Required next live-validation evidence

Before implementing a CDP/FTS adapter, obtain and retain bounded, public, read-only fixtures for: (1) a current competitive tender with an active tender period; (2) an amended tender; (3) a cancelled or terminated process; (4) an awarded/completed process; (5) a direct-award transition linking old and new OCIDs; (6) an open-framework/call-off relationship; (7) a multi-lot process with mixed lot outcomes; and (8) a Welsh devolved procurement case or an explicit exclusion/routing rule.

For each fixture verify HTTP status and content type, exact JSON envelope and OCDS version/extensions, OCID and release IDs, notice type and release tag, publication/update timestamps, tender.status, tenderPeriod dates, lot IDs/statuses, relatedProcess links, pagination and whether the retrieved release history is complete. Cross-check each case against its public notice page. Record response hashes and retrieval times; redact personal or commercially sensitive fields from test fixtures where appropriate.

Do not mark a process `verified_open` based only on a single release tagged `tender`, a future close date, or an aggregate process status that masks closed/awarded lots. Missing pages, incomplete history, conflicting releases, unknown notice types, stale timestamps, or unresolvable identifier links must remain `unverified`.

Decision remains: FTS/CDP is the priority current-regime public procurement source, but no runtime adapter is approved. The endpoint response contract and full lifecycle behavior remain unverified. No runtime code, production write, migration, cron, queue release, supplier-data access, or submission was performed.
## Cross-check against current `main` branch — integration reality

Repository inspection on 2026-12-25 confirms `global-opportunity-discovery-source-reliability-engine.html` on `main` (blob SHA `5cb262ebcfead293cc6770a052fe8d0efc288965`) lists UK Find a Tender as `integration_status: catalog_only` and explicitly states that no live connector is deployed. The same source register's UI text identifies World Bank and TED as the only deployed search functions in that workspace. This is consistent with the lack of any `ocdsReleasePackages` or OCDS tender-status implementation found by repository code search.

The same page warns that a registered source record is not proof a tender is open, a supplier qualifies, or Velora has authority to bid or broker. Its source definitions are catalog metadata, not proof of live endpoint connectivity.

The deployed `supabase/functions/velora-sector-opportunity-source-verifier/index.ts` on `main` (blob SHA `fb85217cde61fd4cdbc0c7e445441388f5f05da9`) defines `source_verified` only as an approved publisher URL returning HTTP 200/206 with bounded page content matching the stored title. It updates `source_verified` and `match_explanation.source_verification`; it does not write `current_status_verification` or `current_status_checked_at`, and its own definition explicitly excludes proof of open status, deadline validity, eligibility, counterparty identity and commercial legitimacy.

### Operational conclusion

- UK Find a Tender is presently a portal-only catalog entry in the checked main-branch source register; no CDP/FTS ingestion connector was found.
- The generic source verifier is not a tender-status verifier and must not be repurposed as one.
- Do not count any FTS portal records as API-ingested or status-verified until an approved source-specific adapter is implemented and independently validated.
- This remains a documentation-only audit update. No source registry, Edge Function, database row, schedule, queue, deployment or production setting was changed.

## TED and World Bank ingestion-pattern audit — 2026-12-25

Read-only inspection of the current `main` branch functions found existing TED and World Bank discovery implementations. These are ingestion patterns only; neither source is approved as a current-status verifier.

### TED

- `supabase/functions/velora-ted-procurement-import/index.ts` calls the public TED v3 Search API and authenticates the invoking Velora user before writing.
- `supabase/functions/velora-scheduled-ted-discovery/index.ts` uses the scheduler secret and admin client, imports standard contract notices, and records publication number, buyer, buyer country, CPV, publication date, deadline and original notice link.
- Both implementations request page 1 only, with a maximum of 100 records. The scheduled importer accepts a bounded limit up to 100, but still sends `page: 1`; pagination is not implemented. The user-triggered importer hardcodes 100.
- Rows are inserted as `source_verified: false`, `eligibility_status: unknown`; the importer does not write `current_status_verification` or `current_status_checked_at`.
- A TED notice's publication number is a useful source identity, but one publication can have lot-specific deadlines. The importer currently collapses the list of lot deadlines to the earliest date. That is not sufficient to decide that all lots are open or closed.
- Follow-up work: prove the exact TED search pagination/total-count contract from live fixtures; preserve per-lot identity/deadlines and amendments; distinguish notice types and publication lifecycle; test deduplication/update behavior; keep current-status decisions separate.

### World Bank

- `supabase/functions/velora-scheduled-worldbank-discovery/index.ts` calls the public World Bank procurement-notices API with `rows=200&os=0`, and sets `pagesToFetch = 1`. The current checked-in code therefore imports at most one latest page per scheduled run, not 12,000 rows in that run.
- The function excludes contract-award notice types and sets an application-facing `status: "expired"` when a parsed deadline is in the past; otherwise it uses `new`. A deadline-derived internal status is not a current publisher-state verification and must not be promoted to `verified_open`.
- After upsert, the function calls the restricted `mark_worldbank_source_verified` RPC with source notice IDs. This establishes provenance against the official dataset according to the execution/verification documentation; it does not establish that the notice remains open, that its deadline semantics are complete, or that a bidder is eligible.
- The current scheduled function's registry notes describe a latest 200-record window. However, `docs/VELORA_EXECUTION_LOG.md` and `docs/VELORA_VERIFICATION_REGISTER.md` contain historical claims about a v8 run fetching 12,000 records and verifying 3,128 records. Those statements do not match the current checked-in implementation inspected on `main`. Treat the 12,000 figure as historical evidence, not current per-run capacity, until deployed function version, commit SHA, schedule configuration and live run record are reconciled.
- A separate user-triggered importer references the Finances One dataset and has a 1,000-record batch description; it is not the same endpoint or execution path as the scheduled World Bank importer. Do not conflate their limits or verification behavior.

### Reusable patterns and guardrails

- Reuse authenticated user-triggered invocation, scheduler-secret invocation, bounded timeouts, source-run records, stable source identifiers, idempotent duplicate keys, source registry health and batched upserts as implementation patterns only after review.
- Do not reuse the World Bank provenance RPC as a current-status verifier. Do not infer open status from a future deadline, a non-award notice type, successful API response, or source provenance.
- Before extending either importer, reconcile Git main with deployed function versions and recent source-run records; verify pagination and source record semantics with bounded public fixtures; preserve lot-level state; and test that inconclusive evidence never changes current-status freshness or releases application queues.
- No runtime code, migration, cron, deployment, production write, queue release, email, or application submission was performed as part of this audit.


## Production World Bank deployment reconciliation — 2026-12-25

Read-only inspection of Supabase project `gecptrxvdjwdtlktmmry` confirms the following live state:

- `velora-scheduled-worldbank-discovery` is ACTIVE at deployed Edge Function version 17. Its deployed source SHA-256 is `8ae0063c4e966758e6c9ee2642175e3bbf3c3c33459fc65a6fcb229ecddfe6ea`.
- The deployed source code requests `rows=200&os=0` and sets `pagesToFetch = 1`; it therefore fetches at most the latest 200 records per scheduled invocation, not 12,000.
- Cron job `velora-worldbank-discovery-hourly` is active with schedule `17 * * * *` (once hourly).
- The source registry row used by this function is `World Bank Group Procurement Notice dataset`, URL `https://projects.worldbank.org/en/projects-operations/procurement?srce=both`. It currently has `enabled=false`, `rights_status=open_data`, `health_status=degraded`; last error is the generic scheduled-import failure and last success is 2026-12-24 19:17:06 UTC.
- The deployed function preflight requires enabled=true, rights_status=open_data and health_status=healthy. Because the current row fails two of these conditions, the function returns HTTP 409 before making a publisher request. Edge request logs show repeated scheduled POST 409 responses on 2026-12-25.
- The latest source-run records show the last successful scheduled run at 2026-12-24 19:17 UTC: 200 fetched, 63 candidates, 0 inserted, 63 duplicates, and source_verified_count=0. The 20:17 UTC run failed. The hourly scheduler continued to invoke the function, but later invocations were rejected by preflight and created no new run records.
- A separate registry row for the retired Data Catalog endpoint records historical HTTP 403/417 failures and is disabled/degraded. Do not treat its historical 12,000-row configuration as current capacity or reactivate it.
- The source registry's current notes explicitly state one latest page of 200 notices per run. This aligns with deployed code and the successful run summaries.

### Operational decision

The immediate production blocker is the source registry gate, not the scheduler. Do not flip enabled or health status merely to clear the 409. First independently revalidate the current publisher endpoint and applicable terms/rights, record a successful bounded read-only health check, and then obtain authorized source-registry approval. Separately, any future pagination expansion requires bounded page limits, deduplication, rate-limit handling, backfill strategy, and tests; do not attempt to fetch 12,000 records in a single hourly execution by assumption.

No registry row, function, schedule, source-run record, opportunity row, queue, migration or production setting was changed during this audit. All queries were read-only.


## World Bank production-versus-main source drift — 2026-12-25

A direct read-only comparison of the ACTIVE production Edge Function v17 source with the same function path on GitHub `main` found a material mismatch. The deployed function is not byte-for-byte the current checked-in source.

### Production v17 behavior

- The deployed version (function ID `a78c3053-22e2-4ac4-84de-87c9b0dd4d92`) performs a source-registry preflight before publisher access. It requires the exact registry row to have `enabled=true`, `rights_status=open_data`, and `health_status=healthy`; otherwise it returns HTTP 409 and makes no World Bank request.
- It requests one bounded page (`rows=200&os=0`) and parses the publisher response without a separate count probe.
- Its code explicitly states that registry permission is administrator-controlled and successful imports do not re-enable or rewrite it.
- Its failure path records a failed run and returns an error; it does not use a successful publisher request as authority to change registry permission.

### Current GitHub main behavior

The current `main` file has a different execution path:

- It has no source-registry permission preflight before the publisher request.
- It performs a separate `rows=1` dataset-count probe before requesting the 200-record page.
- After a successful publisher request, it upserts the source registry with `enabled=true` and `health_status=healthy`.
- Its catch path upserts the registry with `enabled=false` and `health_status=degraded`.

This means deploying the current `main` file could remove the deployed preflight and allow the importer itself to re-enable a source that an administrator or safety process had disabled. That would defeat the production permission gate. The deployed v17 code and main branch must be reconciled before any deployment or source reactivation. Do not resolve this drift by deploying main or by changing the production registry row as a shortcut.

### Evidence and disposition

- Production version: 17, ACTIVE; deployed SHA-256: `8ae0063c4e966758e6c9ee2642175e3bbf3c3c33459fc65a6fcb229ecddfe6ea`.
- GitHub main file blob SHA: `6b66fd7de215484146f0a4d47be8ce27350b20b4`; file content differs from deployed v17.
- Production edge logs show repeated HTTP 409 responses from this function on 2026-12-25, consistent with the preflight rejecting the current disabled/degraded registry row. These skipped calls do not establish a publisher outage.
- No code, registry row, schedule, source-run record, opportunity, queue, migration, or production setting was changed in this comparison.

### Required remediation gates

1. Preserve the deployed administrator-controlled preflight as a required invariant.
2. Reconcile the main-branch implementation to that invariant in a reviewed change; successful API access must never automatically grant registry permission or mark rights/health approved.
3. Add tests proving disabled, degraded, or non-open-data rows cause zero publisher calls and that successful imports never mutate permission fields.
4. Add a deployment drift check comparing the reviewed source artifact with the deployed function content/hash.
5. Obtain independent review and passing CI before any deployment. Keep the source disabled/degraded until a separate, documented publisher endpoint/terms validation and authorized approval are complete.

This finding is documentation-only. It does not authorize deployment, source reactivation, pagination expansion, queue release, or external submissions.


## World Bank canonical Finances One dataset/API contract — 2026-12-25

A fresh inspection of the World Bank Group's official Finances One dataset page and its linked API Explorer establishes a more authoritative source contract than the older project-search endpoint currently used by the scheduled importer.

### Official dataset metadata

- Dataset: Procurement Notice, identifier `DS00979`, owner Finances One / World Bank Group.
- The official dataset page reports 430,209 rows and 16 columns, data as of 2026-12-25, daily update frequency, worldwide economy coverage, and notices published from September 2005 to the present.
- The dataset is classified public and displays Creative Commons Attribution 4.0 International as its license.
- The official API Explorer is linked directly from the dataset page. It identifies the dataset resource as `RS00909`, documents `top` (page size) and `skip` (offset), and states a maximum of 1,000 records per API page. Its generated request URL is `https://datacatalogapi.worldbank.org/dexapps/fone/api/apiservice?datasetId=DS00979&resourceId=RS00909&top=100&type=json`; the supplied all-record examples use `top=1000` and increment `skip` until fewer than the requested number of records are returned.
- The published fields include notice ID, URL, notice type, publication date, project ID/name, bid description, procurement category/method, deadline date, country code/name, region and sector. The dataset description says the deadline is the date by which bids must be submitted.

Official references:
- Dataset page: https://financesone.worldbank.org/d/DS00979
- Linked API Explorer: https://financesone.worldbank.org/api-explorer?id=DS00979
- Finances One Terms of Use: https://financesone.worldbank.org/terms

### Difference from the current Velora scheduled importer

The deployed v17 importer calls `https://search.worldbank.org/api/v2/procnotices` with `rows=200&os=0`; it does not call the dataset-specific Finances One API Explorer endpoint above. The official dataset page and API Explorer therefore establish a canonical dataset/API contract that should be evaluated separately; they do not prove that the older Search API is broken or prohibited. Do not silently switch endpoints or assume that their field names, ordering, identifiers, pagination or response envelopes are interchangeable.

The official API Explorer page itself displayed its request template but no response body or response code during this inspection. A bounded direct read-only request to its generated API URL could not be retrieved by the audit web reader. This is an access limitation of the audit tool, not evidence that the World Bank endpoint is down. A successful API response fixture is still required before changing the importer.

### Rights and operational implications

The official dataset page's CC BY 4.0 label and public classification are positive rights evidence for the dataset, but they do not remove the obligation to follow the Finances One Terms of Use and applicable attribution conditions. The importer should retain source attribution and original notice URLs. The dataset contains published procurement contact fields in some source records; any reuse of personal contact details for outreach must be separately assessed under applicable privacy and e-marketing law and must not be inferred from permission to reuse the dataset itself.

The official API documentation recommends the API for datasets over one million rows and suggests using the JSON download for smaller datasets. This dataset is below that threshold at the inspected 430,209 rows. The API still documents a 1,000-row maximum and offset pagination, but the recommended bulk JSON route may be more efficient for a controlled backfill. Any backfill must remain bounded, resumable, rate-limited, deduplicated, and separately tested; do not launch a 430,209-row import as one scheduled execution.

### Decision

The official Finances One dataset is confirmed public, daily updated, globally scoped and CC BY 4.0-labelled. The canonical API Explorer and pagination contract are documented. However, no successful live API response fixture was obtained in this audit, and the current deployed importer uses a different endpoint. Keep the registry disabled/degraded pending a bounded successful endpoint check, exact response/schema and identity validation, attribution review, and authorized registry approval. This evidence does not authorize re-enabling the source or deploying a changed importer.
