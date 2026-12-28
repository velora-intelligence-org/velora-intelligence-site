# Velora public tender bid-readiness screen

The Action & Approval Centre includes a read-only screen for currently verified-open CanadaBuys records. It does not create commercial applications, mutate opportunity records, contact buyers, submit bids, or mark an opportunity qualified.

## Evidence gates

A record can be labelled **Ready for human review** only when all of the following are present:

- source record marked verified;
- current status explicitly verified open and checked within the previous seven days;
- a valid future closing deadline;
- HTTPS source URL;
- an HTTPS tender-specific submission URL and named submission route;
- identified buyer / contracting authority;
- eligibility explicitly marked eligible or eligible_verified;
- evidenced supplier capability and delivery capacity;
- mandatory supplier documents confirmed complete;
- bid security and fee requirements checked.

Every missing or stale item is returned as an explicit blocker. The evaluator always returns canSubmit=false; readiness only means the record may proceed to human review. The page currently reads the opportunity inventory and displays the first 25 CanadaBuys records ordered by status-check recency.

## Important source limitation

The current CanadaBuys import stores a shared official open-data CSV URL on the records. That URL verifies source provenance but is not, by itself, a tender-specific notice page or bid submission route. A record without a tender-specific portal route remains blocked.

## Human-only actions

Bid/no-bid decisions, eligibility declarations, supplier attestations, bid security, pricing, legal commitments, portal account steps and final bid submission remain human-controlled. No capability, certification, supplier document, prior performance or financial capacity is inferred from a listing.

## Verification

The pure evaluator has Deno tests for expired deadlines, stale/future status checks, missing routes, unknown eligibility, missing buyer and missing supplier evidence. The CI workflow runs these tests. No production data or schedules are changed by the screen.
