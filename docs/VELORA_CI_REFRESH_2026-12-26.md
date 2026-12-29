# Velora CI and preview refresh — 26 December 2026

Repository: `velora-intelligence-org/velora-intelligence-site`
Current main: `977bf603ca23a3db6f5da5ac448f79ef05c1596d`

## Exact-head GitHub Actions results

| PR | Exact head | Run | Result |
|---|---|---:|---|
| #99 World Bank source rights | `36ef9d6129d0e48a08643aa809bafc10447c9374` | `51910564048` | PASS |
| #98 Paystack + revenue operations integration | `9a6a7055de660e19a8f962702b41e2d7316246f2` | `51910774688` | PASS |
| #97 fail-closed email pause | `6f5ca7655232c4a3bd375f65c32396ee3acb56df` | `51909804240` | PASS |
| #96 CanadaBuys deadline preservation | `43471b8ce5a80095fba16934b48746d100bf9969` | `51909174293` | PASS |
| #91 owner approval + atomic audit | `d961ef4d083f91ee240cb9304df4090202220d42` | `51910361946`, `51910361941` | PASS |
| #90 source rights preflight | `a1f3831137c5cf47c46ca92632aba3ecb65d1c95` | `51910183518` | PASS |
| #88 truthful preparation hardening | `4214a8d0cffbdf0ea4f56c17e88d1dea8399297e` | prior exact-head run | PASS |
| #87 bounded Grants.gov verifier | `ffa83cac70d562357600a8200ba3a3957e0afbd2` | `51879717713`, `51879692743` | PASS |
| #85 outbound email helper tests | `2f61d5427a10f89ec2a0b03455323407ed0537ee` | exact-head runs | PASS, but not actual HTTP-handler tests |
| #82 GitHub Pages health hostname | `de7fbf503e928fcb798e774c2a1bc12af1b3d920` | `51867125678` | ACTION_REQUIRED; no jobs ran |
| #78 readiness report | `038e086de3825289b076164d854bb38415fa584e` | `51910850211` | PASS |

The integrated #98 run passed provider-revenue PostgreSQL tests, the general PostgreSQL migration suite, source validation, and Shopify migration/Vault/OAuth tests. #96 passed the isolated PostgreSQL 17 CanadaBuys migration test and full source validation. #91 passed extension/queue, migration, source and Shopify jobs.

## Vercel

- Main SHA `977bf603ca23a3db6f5da5ac448f79ef05c1596d` has a successful preview build on the organisation-linked project.
- PR #96 preview build completed, but the project SSO policy prevents anonymous functional testing of its non-custom preview domain.
- PR #98 has no preview deployment for its exact head. The Vercel check returned a Hobby build-rate-limit failure. No paid upgrade was requested or purchased.
- The user-facing `velora-intelligence-site.vercel.app` domain remains attached to the legacy Vercel project linked to the personal repository. The organisation-linked project is separate; do not transfer the domain without explicit owner approval.

## Limitations

- CI is not independent security review.
- Disposable PostgreSQL 17 fixtures are not a production-equivalent Supabase clone with real Auth claims, RLS, Vault, Edge Function secrets, existing production data, extensions and policies.
- No production migration, merge, promotion, deployment, backup/restore or rollback rehearsal was performed.
- GitHub branch protection and required-reviewer configuration remain NOT VERIFIED.
- No live email, application, merchant authorisation, purchase, payment or legal/financial action was performed.

**Release decision: NOT PRODUCTION READY.** Keep all release PRs draft until independent review, realistic staging, functional preview testing, rollback evidence and owner approvals are complete.
