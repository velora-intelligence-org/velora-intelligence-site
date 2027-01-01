# Velora Remaining Blockers

Only evidence-backed external blockers are listed.

| Blocker | Exact dependency | Safe next action |
|---|---|---|
| Independent security review | `velora-security-reviewers` access or approved reviewer | Review payment, tenant, approval, browser, and source-rights changes |
| Production-equivalent staging | Approved Supabase staging branch/project | Rehearse migrations, RLS, triggers, functions, and rollback |
| Paystack staged verification | Sandbox credentials, test payment, signed webhook delivery | Test duplicate/mismatch/currency/amount/race cases |
| Production deployment | Vercel owner authorization and preview access | Verify exact-head preview and repository/domain linkage |
| Live provider operation | Explicit provider permission and authorized test credentials | Run staged no-send and sandbox operations |
| Branch protection | Ruleset read permission | Verify required checks and reviewer controls |
| Production DNS | Network/DNS availability | Re-run external route health checks |
| Migration authorization | Database owner approval | Apply only rehearsed reviewed migrations |
| Email activation | Workspace owner authorization | Preserve disabled policy until staged review passes |
| Application submission activation | Provider route evidence, security review, user authorization | Preserve human handoff and no-submit behavior |
