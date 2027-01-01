# Source-Run Failure Accounting Follow-Up

This follow-up is based on PR #119 at `a0c97395515754a3fd2f2496b00563192561106c`.
It preserves fetched, candidate, rejected, and inserted counts when five scheduled
importers fail after partial work. Failure paths now also check the exact-token
finalizer's boolean result and expose a `finalization_error` when ownership or
database finalization fails.

The result check and error visibility were applied to all 13 importer paths
covered by the regression contract: Grants.gov scheduled discovery and detail
enrichment, TED scheduled discovery and procurement import, USTDA, World Bank
scheduled discovery and procurement import, AfDB project procurement and
corporate solicitations, KADPPA, freelance, remote-work, and the public-feed
importer.

No live source imports or production database changes were performed. These
changes alter PR #119's head and therefore require fresh independent review,
including the required security-team review, before merge. The Deno type-check
was unavailable in the local environment.
