# Application preparation: 24-hour source-status gate

## Required evidence

An application may enter the preparation provider only when its linked source opportunity has:

- `source_verified = true`;
- `current_status_verification = 'verified_open'`;
- a valid `current_status_checked_at` timestamp;
- a check timestamp no older than 24 hours and not in the future;
- an absolute HTTP(S) original source URL.

The manual preparer checks this immediately after loading the linked opportunity and before downloading or extracting the private CV. The scheduled preparer applies the same rule before downloading the CV or calling Groq/Gemini.

## Queue behavior

When the scheduled worker claims a job whose listing fails the gate, it releases the lease, decrements the attempt counter for this non-attempt, and returns the job to the existing protected 2099 deferral with a `WAITING_FOR_SOURCE_VERIFICATION` reason. It does not mark the application failed or spend provider tokens.

The SQL requeue function releases only jobs whose `last_error` begins with `WAITING_FOR_SOURCE_VERIFICATION`, whose opportunity is source-verified and verified-open, and whose check timestamp is within the previous 24 hours. This preserves unrelated user-confirmation, legal, consent and manual holds.

The CanadaBuys triage refresh applies the same non-future 24-hour rule. Stale, missing, future-dated, closed or otherwise unverified records remain deferred.

## Release and production controls

- This PR changes repository code and adds a migration/test; it does not apply the migration.
- The application-preparation cron remains disabled.
- The CanadaBuys official reconciliation cron remains disabled.
- No production queues are released by this PR.
- A verified-open timestamp is only as trustworthy as its source-specific verifier. The Grants.gov candidate adapter is not yet approved for production open-status verification, and CanadaBuys reconciliation remains gated by its own source-rights PR.
- A passing unit or SQL test does not prove a production listing is open and does not authorize application submission.

The 2099 deferrals are protective controls, not a backlog cleanup target. They must remain in place until source-specific current-status evidence passes the freshness gate.
