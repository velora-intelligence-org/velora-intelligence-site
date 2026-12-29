# Deployed opportunity worker source reconciliation

Captured from Supabase project `gecptrxvdjwdtlktmmry` on 28 Dec 2026 and restored to the repository for review. The restored workers now fail closed behind the shared atomic source-rights reservation helper. This is source parity plus a permission gate, not a declaration that the workers are currently authorized to ingest or independently approved.

| Function | Deployed version | Supabase Edge Function bundle SHA-256 | `verify_jwt` |
|---|---:|---|---|
| `velora-grantsgov-eligibility-retry` | 1 | `614ddcdee5da470e337e562c5b014752230e12b8e7f5a408266d662a0f4e149e` | false |
| `velora-grantsgov-status-reconciler` | 6 | `caf9ef4308a95d664faca63c78e861ebba0b47adceeff355d144fcf0ea868e16` | false |
| `velora-south-africa-etenders-discovery` | 2 | `683801c9ab4fdb00fb091c7e014c91d941f70580ecaf9dff60b43442d7fceba9` | false |

## Observed controls

- All three handlers use the dedicated `secret:velora_scheduler` authentication mode and reject non-POST requests. The false platform JWT setting is intentional in the restored config; it must not be copied to a new function without equivalent handler authentication.
- Grants.gov eligibility retry defaults to dry-run, requires exact opportunity ID, number and normalized title agreement, stores official applicant-type/eligibility text as evidence, and explicitly leaves eligibility unassessed. It does not update current-status verification.
- Grants.gov status reconciliation defaults to dry-run, requires exact ID/number and title match, and only labels an opportunity open when the official status is posted and official opening/closing dates include the current UTC date. Forecasted and ambiguous records remain unverified. Writes are guarded to rows still marked unverified.
- South Africa eTenders discovery writes candidates with `source_verified=false`, `eligibility_status=unknown`, review required, and duplicate-ignore upserts only after source-rights preflight. The importer no longer creates, enables, or marks its own source-registry row healthy. It explicitly limits coverage claims to the official API's represented procurement rather than all national procurement.

## Current production source-rights blockers

- The Grants.gov search registry row currently permits `opportunity_id,title,agency,description,open_date,close_date,eligibility,funding_instrument,award_ceiling,award_floor,url`; the status reconciler also needs the unapproved `number` and `oppStatus` fields; its date fields use the registry's normalized `open_date` and `close_date` names. It records a blocked preflight and makes no request until the missing fields are approved.
- Production has no `Grants.gov Opportunity Detail API` registry row. The eligibility retry therefore records a blocked preflight and makes no detail request.
- Production's South Africa National Treasury eTenders registry row has an empty `permitted_fields` array. The importer therefore records a blocked preflight and makes no request or registry mutation.

## Review caveats

- Restored source was read from the deployed Edge Function bundle; this PR does not deploy or alter production.
- Review source semantics, rate-limit handling, failure accounting, scheduler configuration and provenance before considering future deployment.
- The restored eTenders worker now retries 429 and 5xx responses up to three attempts with capped `Retry-After` / exponential backoff, while failing fast on other 4xx responses. Its retry helper has isolated Deno tests.
- Successful `sector_source_runs` completion writes are now checked; a failed completion write turns the importer into an error rather than returning success with missing counters. Failure-path run and registry write errors are logged explicitly.
- No source is promoted to verified by the eTenders importer. Current-status and eligibility verification remain separate downstream steps.
- No production data, schedules, secrets, grants or Edge Function settings were changed.

## Current-status freshness

The Grants.gov status reconciler also rechecks previously verified-open and verified-not-open records once their last conclusive check is older than 24 hours, and rejects future-dated timestamps. Updates use the previously observed status and checked-at timestamp as an optimistic concurrency guard. The worker remains unscheduled and fail-closed until the registry explicitly permits every required field, including `oppStatus`; no production source request is authorized by this code change.
