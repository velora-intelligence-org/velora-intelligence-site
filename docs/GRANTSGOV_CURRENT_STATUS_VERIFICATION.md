# Grants.gov current-status verification boundary

## Official source contract

The worker uses only the public Grants.gov Applicant Search API:

- Search2: https://api.grants.gov/v1/api/search2
- fetchOpportunity: https://api.grants.gov/v1/api/fetchOpportunity
- API guide: https://www.grants.gov/api/api-guide
- API terms: https://www.grants.gov/api/terms-conditions

The two endpoints require no authentication. The API terms permit searching, displaying, analysing, retrieving and viewing Grants.gov data, require prominent attribution, prohibit falsely representing or modifying the source content, and reserve the right to limit API calls.

Required fields are explicitly scoped in `sector_source_registry.permitted_fields`: `id`, `number`, `title`, `oppStatus`, `openDate`, and `closeDate`. The migration appends these fields and records the API-specific terms URL/attribution only on the exact existing source row when it is already enabled, healthy, open-data and public-no-key. It does not enable the source or alter its rights state.

## Verification rules

1. The worker checks source registry identity, enablement, health, access mode and exact permitted fields before contacting Grants.gov.
2. Each record is checked sequentially through both official endpoints.
3. The numeric source ID, opportunity number and title must match exactly after safe title normalization.
4. Duplicate, missing, malformed, unsupported or inconsistent evidence remains `unverified`.
5. Only an exact identity with a conclusive publisher status may set `source_verified=true`.
6. `posted` with an expired or malformed close date is not verified open. Forecasted, closed and archived records are not verified open.
7. A conclusive check updates `current_status_checked_at`. An inconclusive attempt records its retry time but does not refresh the verified-status timestamp.
8. Updates use compare-and-swap predicates to avoid overwriting concurrent source or status changes.
9. The worker never changes deadlines, eligibility, application content, queue state, submissions or receipts.

## Unverified API behavior — release blocker

The official documentation describes the Search2 `oppNum` request field and the `oppStatus` response field, but the documented examples do not prove exact-number lookup behavior or complete retrieval of closed/archived records. The adapter therefore requires the response itself to contain exactly one record whose numeric ID, opportunity number and normalized title match the stored record. Zero, duplicate, conflicting or malformed matches remain `unverified`.

This code is a candidate implementation, not an approved production adapter. No live Grants.gov API request or staging canary has been performed. Before any deployment or commit-mode use, an authorized official staging test must demonstrate exact-number lookup, positive and negative identity cases, and the supported status behavior. If the publisher API cannot provide those guarantees, reject this adapter and keep records unverified. Production deployment and recurring scheduling remain separately gated.

## Safe operation

- Maximum three records per invocation; requests are sequential.
- The default is `commit=false`. A caller must explicitly pass `{"commit":true}` to persist evidence.
- No cron job is created or activated by this change.
- The worker is not deployed by this PR.
- Tests use synthetic API responses and never contact Grants.gov.
- After independent security review, staging validation and a separate authorization decision, the worker can be invoked in staging with a test dataset. Production activation requires its own approval.

## Attribution

The application must prominently display:

> This product uses the Grants.gov API but is not endorsed or certified by the U.S. Department of Health and Human Services.
