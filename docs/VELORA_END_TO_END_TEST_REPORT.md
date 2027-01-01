# Velora End-to-End Test Report

**Commit:** `e39941f37960fe0a7c2af52e47843f1b8cf85519`
**Environment:** Local repository validation and disposable PostgreSQL/Node test tooling

## Results

| Check | Result |
|---|---|
| `node tools/validate-site.mjs` | Passed |
| `node --test tools/test-*.mjs` | 99 passed, 0 failed |
| PostgreSQL 17 opportunity verification fixture | Passed |
| PostgreSQL 17 provider access migration fixture | Passed |
| PostgreSQL 17 manual revenue RPC fixture | Passed |
| PostgreSQL 17 public schema permission-boundary fixture | Passed after fixture applied the migration |
| PR #283 exact-head source validation rerun | Passed at `028b8c7e00e8c3987ac46e88ee7cad5cc240992f` |
| PR #283 exact-head public-schema validation rerun | Passed at `028b8c7e00e8c3987ac46e88ee7cad5cc240992f` |
| Static source validation | Passed |
| Current-main source/health Actions | Passed for exact SHA |
| Production HTTP routes | Not executed successfully due DNS resolution failure |
| Production database | Read-only historical evidence only; no live write |
| Paystack sandbox | Not authorized/executed |
| Email provider | Mocked tests only |
| Browser portal submission | No live portal submission |
| Application receipt | No authentic live submission evidence |

## Exact commands

```bash
node tools/validate-site.mjs
node --test tools/test-*.mjs
git rev-parse HEAD
gh pr list --state all --limit 100
gh api repos/velora-intelligence-org/velora-intelligence-site/actions/runs?per_page=20
```
