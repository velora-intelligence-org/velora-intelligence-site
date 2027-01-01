# Sector opportunity current-status verification

The source verifier and current-status verifier establish different facts.

- `source_verified=true` means an approved publisher URL was reachable and the bounded page content matched the stored opportunity title. It does **not** establish that an opportunity is open.
- `current_status_verification=verified_open` is written only when the exact stored title matches, the publisher page contains an explicit open signal, and there is either a future deadline or (when no deadline is supplied) a publication date no older than 30 days.
- `current_status_verification=verified_not_open` is written only when the exact stored title matches and the publisher page contains an explicit closure signal. Closure signals take precedence over open signals.
- `unverified` is retained when the page is unreachable, the title differs, the source is not approved, the deadline is past or malformed, publication evidence is stale, or the page has no explicit open/closure signal.

Examples of open signals include “applications are open”, “accepting applications”, “apply now”, “open for bids”, “bids are invited”, “accepting proposals”, and “open tender”. Examples of closure signals include “no longer accepting applications”, “position has been filled”, “applications are closed”, “tender has been cancelled”, and “submission period has ended”.

The generic page verifier does not overwrite current-status decisions made by source-specific official APIs such as Grants.gov and CanadaBuys. It can refresh its own prior decisions or rows previously marked unverified. Both `current_status_verification` and `current_status_checked_at` are compared before update so a concurrent source-specific verifier wins.

Unverified page checks use a 15-minute retry backoff. Generic verified status is refreshed after 24 hours. The preparation gate remains unchanged: only `verified_open` with a fresh check can pass. A checked-at timestamp on an unverified record never makes it eligible for preparation.

This classification is evidence about the publisher listing only. It does not establish eligibility, applicant fit, employer legitimacy, provider automation permission, or a successful application route. It does not submit applications or activate workers.
