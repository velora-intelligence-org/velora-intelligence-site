# Velora Security Review Register

**Status:** Open findings require staged validation or independent review.
**Independent review:** `velora-security-reviewers` - unavailable through the active session.

| Issue | Severity | Remediation | Regression coverage | Independent review |
|---|---|---|---|---|
| Shared Paystack service-role receipt writes | Critical | Isolated database verifier boundary and exact order/amount/currency binding | PR #220 and migration tests | Pending |
| Revenue trigger identity assumptions | Critical | No broad service-role ledger access; dedicated executor design required | PR #278 blocker record | Pending |
| Submitted application receipt self-certification | Critical | Require owner/independent evidence and current route verification | Browser and submission tests | Pending |
| Browser and ATS route trust | High | Exact HTTPS official host and persisted verification flag | 92 Node tests and browser suite | Pending |
| Outbound email/negotiation | High | Fail closed with suppression, approval, rate, and audit boundaries | Email test suites | Pending |
| Source importer authorization | High | Rights preflight and exact source registry checks | Source-rights and importer tests | Pending |
| Tenant isolation in submission and worker paths | Critical | Creator/workspace membership and lease ownership checks | PostgreSQL and Node regression suites | Pending |
| Production source/function drift | High | Preserve and compare deployed-only sources; no blind replacement | Recovered source inventory | Pending |
| Secret handling | Critical | Environment and Vault only; never print or commit secret values | Static secret-literal validation | Pending |

No finding may be marked resolved until the relevant change is staged, reviewed, merged with passing
exact-head CI, and verified against an equivalent schema and permissions.
