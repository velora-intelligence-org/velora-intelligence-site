# Outbound email safety review refresh — 26 December 2026

Repository: `velora-intelligence-org/velora-intelligence-site`
Current main: `977bf603ca23a3db6f5da5ac448f79ef05c1596d`

## Live production state

- Three communication-policy rows remain disabled for email, auto-send and auto-negotiation. External-message approval is required and the configured daily automatic-send cap is zero.
- The email auto-sender cron is inactive. The reply-monitor cron is active.
- Production does not contain `velora_email_suppressions` or `velora_email_delivery_review` in the queried public schema, and the suppression-recording RPC was not found in the production routine inventory.
- No live email was sent during this audit. The disabled policies and inactive sender cron are not proof that the entire sending route has been independently tested.

## Code and CI evidence

- Main contains shared suppression/prospect/claim helpers and reply-monitor reconciliation logic.
- Main reply-monitor code revisits pending notifications on later scans, links only when exactly one action matches, and uses conditional updates that preserve reviewed/dismissed records. Unit tests cover the unique-match and review-preservation behavior. Production schema support remains absent.
- PR #85's exact-head CI passes shared-helper tests for suppression, lookup failures, prospect approval, claim contention and mocked provider behavior. These tests do **not** invoke both actual HTTP handlers, `velora-email-auto-sender` and `velora-action-dispatcher`, through their route/middleware/runtime.
- PR #97 adds a fail-closed sender pause: only the exact explicit server-side value `VELORA_EMAIL_AUTOMATION_PAUSED=false` releases the pause. Its exact-head CI run `51909804240` passed. The code is not deployed.
- Earlier PRs #57–#59 and #71/#81 were closed or superseded; no duplicate email implementation should be merged.

## Not verified / outstanding

1. Actual route-level no-send tests for both Edge Function HTTP handlers, using mocked provider calls and injected/mock Supabase dependencies.
2. Provider invocation proof for a valid approved action through the real handler, with only a mock provider.
3. Production suppression schema, bounce/complaint/unsubscribe ingestion, do-not-contact checks and atomic claim constraints.
4. Persisted temporary-deferral schema and expiry behavior. Do not treat synthetic legacy rows as proof that the production schema supports this feature.
5. Gmail thread matching across the complete relevant candidate universe; a bounded recent-action set cannot prove global uniqueness.
6. Real Supabase staging tests for Auth claims, RLS, tenant isolation, Vault and Edge Function runtime.
7. Fresh independent security review of the current exact heads.

## Safety and disposition

- No real email, reply, unsubscribe, suppression, Gmail reconciliation or contact update was performed.
- Do not enable email policies, activate the sender cron, raise the daily cap or send outreach until the schema is deployed through approved staging, route-level tests pass, independent review is complete and the owner approves release.
- Current email state: **BLOCKED for production automation; disabled by policy and cron**.
