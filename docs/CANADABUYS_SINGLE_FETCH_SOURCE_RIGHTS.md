# CanadaBuys single-fetch source-rights boundary

## Official source and licence

- CSV: https://canadabuys.canada.ca/opendata/pub/openTenderNotice-ouvertAvisAppelOffres.csv
- Dataset record: https://open.canada.ca/data/en/dataset/6abd20d4-7a1c-4b38-baa2-9525d0bb2fd2
- Licence: https://open.canada.ca/en/open-government-licence-canada/
- The Open Government Licence – Canada permits commercial reuse subject to attribution and excludes personal information and third-party rights.
- Attribution retained with imported records: “Contains information licensed under the Open Government Licence – Canada.”

## Allowed source scope

The source-intake row must authorize `discover`, `ingest`, `read_public_records`, and `verify_current_status`, with `rights_status=permitted`, `automation_allowed=true`, a connected status, public-feed access, and no authentication requirement.

The sector source registry must be enabled, marked `open_data`, use `public_no_key`, and permit only the fields used by the adapter:

- `notice_title`
- `buyer`
- `publication_date`
- `closing_date`
- `notice_url`
- `reference_number`
- `solicitation_number`
- `tender_status`
- `procurement_category`

Free-text tender descriptions and personal contact details are deliberately not ingested. The adapter stores public notice metadata and the official notice link only.

## Rate and execution policy

- The dataset refresh cadence and registry policy are daily (1,440 minutes).
- The scheduled CSV connector checks both registries and the `next_check_at` claim before making any external request.
- A successful scheduled run performs exactly one CSV download. It uses that same parsed payload to import new open notices and reconcile current status on matching existing opportunities.
- Only conclusive statuses are reconciled. An open notice with a missing/date-only/unparseable closing timestamp, or an unrecognized status value, remains inconclusive rather than being mislabeled verified-not-open.
- The separate `velora-canadabuys-official-reconcile` endpoint is a no-fetch blocked stub. Its cron schedule remains disabled.
- Dry-run requests return cached status only and do not download the CSV.
- Redirects are blocked, the response is capped at 10 MB, and imported notice URLs must remain on `canadabuys.canada.ca`.

## What the connector does not establish

- Supplier eligibility is not verified.
- Bid submission permission is not verified.
- No bid, application, contract, payment, outreach or legal declaration is submitted.
- A successful source reconciliation is not an applicant-side receipt or revenue event.

The forward migration `20261229170000_canadabuys_single_fetch_rights_gate.sql` adds the narrowly required action and field permissions and aligns the source-intake refresh interval to 1,440 minutes. It does not enable or modify cron schedules. Apply only after independent review and staging/rollback validation.


## System-importer attribution

The `sector_opportunities.created_by` column is nullable in the production schema. CanadaBuys source-imported rows therefore set `created_by = NULL` to represent system-owned ingestion rather than falsely attributing records to a human account. The connector must not embed a user UUID. Existing historical CanadaBuys rows are not rewritten by this change; their attribution requires a separately reviewed data-reconciliation plan and must not be silently modified by this source connector.
