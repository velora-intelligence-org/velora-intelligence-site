# Velora readiness refresh — 2 January 2027

## Decision

**NOT PRODUCTION READY.** This refresh records verified repository, CI, and hosting state after the 2 January merge of PR #360. It does not replace the last full read-only production data audit (26 December 2026); opportunity, application, revenue, cron, Supabase schema, and deployed Edge Function figures from that audit must be treated as historical until re-read.

No production Supabase migration, Edge Function deployment, scheduler activation, secret change, live email/outreach, application submission, payment, or Vercel deployment was performed as part of this refresh.

## Repository and verification

- Repository: `velora-intelligence-org/velora-intelligence-site`; branch: `main`.
- Current main commit: [`f14e67b64c330d34896822b79b469e2f0ba6f535`](https://github.com/velora-intelligence-org/velora-intelligence-site/commit/f14e67b64c330d34896822b79b469e2f0ba6f535).
- PR [#360](https://github.com/velora-intelligence-org/velora-intelligence-site/pull/360) merged at 2027-01-02 10:58:38 UTC after an approval. It adds test-only assertions for the sector opportunity verifier's optimistic-concurrency predicates and requires stale/no-row outcomes to be represented as partial source-run completion rather than success.
- PR #360 exact-head workflows passed: Velora source validation, action approval/audit hardening tests, and public-schema permission boundary tests. The Grants.gov official staging contract was skipped; this is not a pass.
- Main push validation for the merge commit passed, including the PostgreSQL 17 migration test job and its opportunity verification/source-rights write-guard test, source-run recorder/verifier trust-boundary tests, source reservation concurrency tests, and other existing database/runtime suites.
- The GitHub Pages deployment workflow for the merge commit completed successfully. This is distinct from Vercel production hosting.
- The stronger verifier assertions are static source-contract coverage. They do **not** constitute a true simultaneous multi-session test of two verifier transactions. That concurrency proof remains outstanding.

## Vercel hosting — two projects, two deployment histories

The repository is linked to two Vercel projects; they must not be conflated.

| Project | Production deployment observed | Commit | Aliases / significance |
|---|---|---|---|
| `velora-intelligence-site` (`prj_I3GYOlLZ50ktUQ78BgRI6NOBCCdV`) | READY; deployment `dpl_AUN1TjcABysyyCn2331oMMbbQrXV` | `75014fa862d35ee881258714d52b58290b060262` | Owns `velora-intelligence-site.vercel.app`, the previously designated canonical hostname. |
| `velora-intelligence-site-org` (`prj_NzLmR3VOgwvPhv9CILsLqXweNz18`) | READY; deployment `dpl_6dAYsuuap88VhTtJ8EKBYtu9ckDK` | `5b9422ef3b0ce9803b6ac52a7f54c941219936cc` | Owns `velora-intelligence-site-org.vercel.app`; connected to the organisation repository. |

Both observed deployments are from `main`, but both commit SHAs predate current main `f14e67b`. Therefore, neither observation proves that the latest main commit is deployed. The previously designated canonical hostname still resolves to the legacy project and its older commit. The organisation-linked project has a separate hostname. No domain transfer, alias promotion, or production deployment was attempted; any such action requires explicit owner authorization and a verified release plan.

## Open engineering dependency

- PR [#142](https://github.com/velora-intelligence-org/velora-intelligence-site/pull/142) remains open and unmerged. It has two approvals but is based on the stale stacked branch `security/run-binding-regression-and-ci`, not current main. Its parent PR #139 is closed unmerged. Do not merge PR #142 as-is or treat its approval as approval of an independently rebased patch.
- A future source-run attestation release still needs a coherent, independently reviewed dependency stack, exact-head CI, a true verifier trust boundary, external key/workload identity, production-compatible migration and rollback plan, and staging proof. Shared service-role credentials do not establish a unique importer identity.

## Release blockers carried forward

The 26 December full production audit remains the latest complete production-data snapshot. Its critical findings remain release blockers until independently rechecked and resolved, including:

- production schema and deployed Edge Function drift from repository main;
- missing production source-run attestation/verifier objects and trust boundary;
- no verified production submission adapters or applicant-side receipt verification;
- application preparation and automatic sending disabled, with no verified-open employment/freelance opportunity cohort at the time of that audit;
- Paystack/referral receipt integrity differences between deployed functions and repository code;
- no production-equivalent staging environment, backup/restore rehearsal, or rollback rehearsal;
- leaked-password protection disabled in the last observed Supabase security configuration;
- no evidence that production migrations, functions, schedules, and user-facing workflows have passed an end-to-end release test.

Historical production counts and settings must not be represented as current values without a fresh read-only audit.

## Next safe work

1. Add and run a true PostgreSQL 17 two-session stale-CAS integration test for opportunity verification; preserve the distinction between a simulated SQL race and the actual application-level verifier path.
2. Reconcile the source-run attestation PR stack against current main and selectively port only self-contained, reviewed changes; do not merge stale stacked history.
3. Refresh Supabase production schema, migration, function-version, schedule, security-advisor, and data snapshots read-only.
4. Resolve the Vercel project/domain ownership and deployment-target decision with the owner; then verify a current-main preview before any production promotion.
5. Keep production migrations, function deployments, schedule activation, external communications, submissions, payment operations, secret changes, domain changes, and paid upgrades gated by the required authorization and independent safeguards.

**Overall release decision: NOT PRODUCTION READY.** CI success is repository evidence, not production acceptance.
