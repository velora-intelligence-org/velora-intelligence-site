# Sector opportunity current-status verification

The source verifier and current-status verifier establish different facts.

- source_verified=true means an approved publisher URL was reachable and the bounded page content matched the stored opportunity title. It does **not** establish that an opportunity is open.
- The generic page verifier may record diagnostic phrases and dates, but it must never set verified_open or verified_not_open. Generic page text, page-template calls to action, exact title matches, and deadlines can refer to a different record or a general publisher page.
- Only a source-specific adapter that matches a stable record identifier and reads an authoritative record-level status field may set verified_open or verified_not_open. Examples include an official structured API status field or a publisher dataset with a documented status code.
- Missing, ambiguous, stale, conflicting, inaccessible, redirected, malformed, or identity-mismatched evidence remains unverified.

The generic page verifier still performs bounded HTTPS reachability and title matching for source provenance. It records open/closure phrases, dates, response metadata, and reason as diagnostics only. Its current-status write is limited to unverified plus an attempt timestamp used for retry backoff. It cannot promote a record based on phrases such as "apply now", "applications are open", "position filled", or a future deadline.

Prior generic-method verified statuses are immediately rechecked and downgraded to unverified by the safer classifier. Source-specific API decisions are preserved and cannot be overwritten by generic page checks. Compare-and-set predicates on both current-status fields ensure a concurrent source-specific verifier wins.

Unverified page checks use a 15-minute retry backoff. The preparation gate remains unchanged: only source_verified=true plus current_status_verification=verified_open with a valid, non-future check timestamp no older than 24 hours can pass. A checked-at timestamp on an unverified record never makes it eligible for preparation.

Current source-specific candidates:
- Grants.gov Search2 current-status worker: bounded to three sequential records, exact numeric ID + opportunity-number + title matching, official status/date validation, source-rights/permitted-field preflight, dry-run by default, compare-and-set persistence. It is not deployed as a dedicated Edge Function at the observed production snapshot and has no confirmed scheduled canary.
- CanadaBuys official reconciliation: separate source-specific path; retain its own source-rights, schema, and release gates.

This classification does not establish applicant eligibility, applicant fit, employer legitimacy, provider automation permission, or a successful application route. It does not submit applications or activate workers.
