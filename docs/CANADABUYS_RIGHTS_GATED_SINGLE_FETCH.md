# CanadaBuys rights-gated single-fetch connector

## Current authorization snapshot

The production source-intake row is marked connected and permits the public feed, discovery, ingestion and reading public records. It does **not** currently authorize `verify_current_status`, and its refresh interval is 360 minutes.

The matching source-registry row is enabled, healthy, and marked open data under the official Open Government Licence. Its rate policy permits one sequential fetch per 24 hours. Its current permitted fields are limited to:

- `notice_title`
- `buyer`
- `publication_date`
- `closing_date`
- `notice_url`

The connector's reconciliation requires additional fields (`reference_number`, `solicitation_number`, `tender_status`, and `procurement_category`) and the `verify_current_status` action. It also requires a daily-or-slower intake refresh cadence. The current production records do not satisfy these requirements.

## Fail-closed behavior

The connector checks both source-intake and source-registry records before claiming a run. It repeats the rights check immediately before the single external request. It requires the official CSV URL, public/no-key access, the official licence host, a healthy enabled registry row, all required actions and fields, and a 1,440-minute minimum refresh interval.

With the current production rights snapshot, the connector returns a blocked response and performs **zero external requests**. The old `velora-canadabuys-official-reconcile` endpoint is a no-fetch blocked stub. A single bounded download is allowed only after a human-authorized source-rights update satisfies the complete preflight.

The lease-recovery and atomic-finalization migrations manage run state only. They do not change `permitted_fields`, `permitted_actions`, `rights_status`, source URLs, or the refresh interval.

## Explicitly not done

- No source-registry rights were expanded or self-certified.
- No source-intake permissions or refresh interval were changed.
- No CanadaBuys request was made during this implementation.
- No cron schedule was enabled, disabled, or modified.
- No production migration or Edge Function deployment was performed.
- No bid, application, supplier eligibility or award decision was submitted or inferred.

A rights reviewer must authorize any change to the source-intake actions, registry fields, and daily refresh policy before the connector can perform a fetch.
