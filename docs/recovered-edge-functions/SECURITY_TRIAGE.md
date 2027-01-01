# Static security triage of recovered Edge Function snapshots — 2026-12-31

**Scope:** 22 source snapshots recovered from the deployed Supabase project and archived under this directory. This is a static triage, not a security audit or proof of exploitability. No production code was changed.

## Findings requiring independent review

### 1. Hard-coded tenant and actor identifiers

The following deployed snapshots contain literal UUIDs in source:

- `scheduled-opportunity-discovery`: organization ID `fe577b61-ce5a-4a47-9663-32cf9a19b2d7`.
- `velora-canadabuys-csv-connector`: organization ID `fe577b61-ce5a-4a47-9663-32cf9a19b2d7`, source ID `74766e20-30b4-48e5-9360-f59a970c10c3`, and creator ID `b07f388c-71a4-42d4-9656-71167f21a8fc`.
- `velora-global-source-connector-engine`, `velora-grantsgov-eligibility-retry`, `velora-grantsgov-status-reconciler`, `velora-nigeria-open-contracting-discovery`, `velora-proposal-generator`, `velora-referral-revenue-engine`, `velora-route-finder`, `velora-scheduled-freetender-discovery`, `velora-south-africa-etenders-discovery`, and `velora-uk-procurement-discovery`: organization ID `fe577b61-ce5a-4a47-9663-32cf9a19b2d7`.
- `velora-referral-revenue-engine`: also contains creator ID `b07f388c-71a4-42d4-9656-71167f21a8fc`.
- `velora-taraba-ocds-import`: contains organization ID `fe577b61-ce5a-4a47-9663-32cf9a19b2d7` and another literal UUID `2ca8909d-dc4c-4b77-9245-4bb426d0c528`; its role must be identified before any source promotion.

These constants may reflect single-workspace deployment configuration, but they are not safe defaults for a multi-tenant global product. Review tenant binding, owner binding, source ownership, and whether each function should derive the active organization from trusted server-side context.

### 2. Authentication and privilege boundaries

Static scan found service-role references in `commerce-operations`, `paystack-verify-`, `velora-platform-connection`, `velora-referral-revenue-engine`, and `velora-taraba-ocds-import`. This is not itself a vulnerability; reviewers must establish where privileged clients are created, which routes can reach them, and whether user/tenant authorization precedes every privileged operation.

Several snapshots expose CORS logic and/or call external APIs. Review exact origin allowlists, preflight handling, redirect policy, SSRF protections, response-size/time limits, provider rate limits, and whether any request-controlled URL is fetched.

### 3. Special cases found

- `velora-source-shape-inspector` is a one-line 404 stub, not a functional connector implementation.
- `velora-agent-` is a generic Supabase server example using publishable/secret auth modes, not an evident production agent implementation.
- `velora-shopify-sync` is deliberately disabled and returns HTTP 410. Preserve that fail-closed state until its replacement is reviewed.
- `velora-canadabuys-csv-connector` contains hard-coded organization, source and creator IDs and an explicit `commit=true` import path. Its authorization and ownership assumptions require review before it is promoted into the source tree or invoked.
- The simple literal scan did not identify obvious long API-key/secret/password assignments. This is not a guarantee that no credentials or sensitive data are present; a full secret scan and review of environment-variable handling is still required.

## Recommended reviewer decisions

For each function, record one of: `safe to reconstruct`, `reconstruct with tenant/auth changes`, `keep disabled`, `replace with maintained implementation`, or `retire after dependency analysis`.

Do not promote or deploy any archived file directly. Do not change live function settings, secrets, schedules or database grants as part of this triage.
