# Velora Project Completion Ledger

**Snapshot:** 2026-12-27  
**Repository:** `velora-intelligence-org/velora-intelligence-site`  
**Default branch:** `main`  
**Audited main SHA:** `033a7a1aa02f474b555f5ce4ab7731b62be5668a`  
**Supabase:** `gecptrxvdjwdtlktmmry` / `eu-west-1` / PostgreSQL 17  
**Workspace:** `fe577b61-ce5a-4a47-9663-32cf9a19b2d7`  
**Release decision:** **NOT READY**

This is the single working ledger for release blockers. A status is not complete unless the acceptance test and evidence are recorded. A pushed commit is not a merge, deployment, migration, or activation. This snapshot is read-only with respect to production: no production migrations, function deployments, scheduler changes, live sends/submissions, Vercel promotions, paid upgrades, or merges were performed.

## Evidence-backed workstream ledger

| ID | Workstream / owner | Dependency | Acceptance test / evidence required | Status at snapshot | Next action |
|---|---|---|---|---|---|
| L-01 | Repository baseline — Release engineering | None | Re-read main SHA, repository instructions, workflow inventory, PRs and branches; retain exact SHAs and CI runs | **Partially verified** — main is `033a7a1aa02f474b555f5ce4ab7731b62be5668a`; root `AGENTS.md` absent; 7 workflow files identified; current inventory is 53 open PRs (the initial count was 45); PR #147 closed as a superseded duplicate; PR #153 adds provider-only revenue receipt verification | Complete remaining per-file diff review, noncritical exact-head CI matrix, branch ancestry and authoritative feature/source mapping |
| L-02 | PR consolidation — Engineering lead | L-01 | For every open PR, record base/head SHA, changed files, CI, review, dependencies, overlap, mergeability and disposition; preserve useful branch history | **In progress** — 53-PR metadata/base/head inventory and initial classification table recorded below; source-rights, attestation, CanadaBuys, recovered-framework and global-coverage stacks mapped; no PR merged | Finish per-file diff review and CI evidence for the remaining stacked branches; rebase or disposition stale branches only after useful work is preserved |
| L-03 | Source rights and importer integrity — Security + source owners | L-02; independent review | Exact organization/name/URL preflight before request/write; permitted-field enforcement; fail-closed tests; source-owner evidence | **Blocked** — live registry: 91 records, 65 unreviewed (all disabled: 31 manual, 25 public-no-key, 9 API-key/OAuth/licensed), 5 restricted (all disabled), 2 manual-only (1 enabled), 19 open-data (11 enabled, 8 disabled); 12 enabled total. Deployed active connectors sampled include missing source-rights preflight. PR #119 current exact head `fc2fb4c7b31c89ac1c7475ccbd3f3348c28a62b7` is 93 commits ahead of main and needs current-head CI confirmation; earlier head `239b89a2f6ccc65093b0585fb34f5c69a017d4d8` passed source validation, public-schema permission boundary, and action approval/audit workflows (runs `52165269528`, `52165269409`, `52165269373`). It gates the individual source verifier and KADPPA, World Bank, TED, USTDA and remote-work/freelance importer paths; removes importer-side source registry self-registration/health self-attestation; restricts remote-work discovery to the exact rights-approved Himalayas endpoint; records source-run IDs; serializes status verification and limits each verifier run to one listing per publisher. The legacy member-authenticated source-run RPC is disabled for all API roles. Himalayas application links are preserved unchanged in `submission_url`, with visible publisher attribution and stable `guid` deduplication. Stacked PR #149 current head `53e8d9bbea4e8556c7fedfa642309a4a748f118d` adds a durable atomic per-source reservation, transaction advisory locking and a concurrent two-session test; all five exact-head jobs passed in run `52236463939`, including PostgreSQL migration, OAuth E2E, source validation, Vault runtime and migration tests. Its base is two commits behind current #119 head, so it is diverged and must be reconciled before merge. The #149 migration/helper must be applied after #119 in dependency order. PR #151 current head `ed99a811a518c9ff1de54c2a7e5aa25dc19ec7d6` aligns Grants.gov search/detail and source verification with exact permitted field scopes; no exact-head CI run is present. Its base is three commits behind current #149 head, so it is diverged and must be reconciled before merge. None of these branches has been merged or applied to production. Earlier main-based source-rights implementation at `2a3fb8ca5218caeb2b63070eb0e73695ec354788` passed source validation and public-schema permission tests (runs `52162680827`, `52162680919`). The exact current registry inspection confirms several intended TED/USTDA/AfDB sources remain disabled, degraded, unreviewed or registered under different manual-fallback identities; the gate correctly prevents those importers from proceeding until registry review. Production registry inspection confirms several intended TED/USTDA/AfDB sources are currently disabled, degraded, unreviewed or registered under different manual-fallback identities; the gate correctly prevents those importers from proceeding until registry review. PR #128 remains stacked on a non-main base and is not mergeable as a standalone PR | Complete exact-row rights review and independent security review; verify all active importer paths before any activation or deployment |
| L-04 | Signed source-run attestation — Security + database engineering | L-03; key management | V2 finalizer fingerprint integrated in signed manifest and SQL persistence; TypeScript/PostgreSQL parity; success/rollback/post-commit retry/changed-payload/key-rotation/concurrency tests | **In progress / blocked** — PRs #121–143 contain stacked and overlapping attestation fixes; run-ID binding, INSERT success guard, immutability and TED atomicity are separate branches. No production key provisioning or migration | Select one canonical cumulative chain; test TED and World Bank independently; obtain independent security review |
| L-05 | CanadaBuys and recovered importers — Integration engineering | L-03 | Exact production registry identity, permitted fields, URL identity, fail-closed preflight before CSV/network and writes; Deno + PostgreSQL contract tests | **In progress** — PRs #123, #124, #128, #138, #141; PR #128 current head is `e6a9319b2aae1795cb117a732ffaad150efdb698`; latest exact-head source validation run `52161271774` was in progress at audit | Reconcile branch ancestry, run exact-head CI, confirm source-owner notes, keep writers unwired until rights approval |
| L-06 | Country/sector coverage and discovery — Data engineering | L-03 | Publisher-backed country/sector/source evidence, freshness and rights; distinguish directory entries from working coverage | **Not ready** — all 4,233 live country-sector rows are `not_assessed`; 347 have an evidence URL but no assessed status | Review each row against actual official publisher evidence; preserve unassessed state until proven |
| L-07 | Application preparation and submission — Applications engineering + security | L-03, L-04, L-06 | Recover backlog; validate AI/provider fallback and document extraction; truthful CV output; provider-specific route/permission; authorization, worker ownership and provider-confirmed receipts | **Blocked by source verification and owner-controlled execution settings** — 63,873 opportunities; 932 verified-open and 62,861 unverified. The 2,107 jobs deferred to 2099 comprise 2,057 attempts=0 and 50 attempts=1, all tagged `WAITING_FOR_SOURCE_VERIFICATION`. All 2,107 linked opportunities have `current_status_verification='unverified'` and no `current_status_checked_at`: 1,506 are not source-verified and 601 are source-verified but have never had current status checked. The active q5m requeue function only releases jobs when source provenance is verified and current status is `verified_open` within 7 days; it is behaving safely. The application-preparer cron is inactive and `velora_application_preparation_is_enabled()` returns false; neither will be enabled by this work. Deployed preparer v16 `index.ts` exactly matches main; it validates the owner's private CV path, PDF type, 8 MB/20-page/text limits, uses Groq primary and Gemini only with explicit fallback opt-in, and is capped at one job per invocation. It prepares drafts only. PR #146 current-main receipt/heartbeat correction at exact head `8d6042db1423d1ed3c499e61b72ed212ab46c4c9` has source validation and browser-worker validation passing (runs `52167139662`, `52167139676`). PR #148 current head `36c6ea40ea135dc45d155542ebf5b7b509ad9748` is draft and currently reported non-mergeable; its latest exact-head workflow list is empty. Earlier head `b02a17bc8399e9389faf88173bfa690722b44a8c` passed five jobs, but that result does not apply to the current head. The migration adds server-only attestation guards and invalidates prior untrusted route/adapter evidence; this must be validated on the exact head before reliance. No queue rows were requeued and no provider calls or submissions were made | Complete source current-status verification through #119/#149/#151; run isolated queue/worker tests; then obtain separate owner/cost approval before enabling production preparation; keep provider-specific submission authorization and receipts as separate release gates |
| L-08 | Revenue, Paystack and commerce — Payments engineering | Tenant/authorization review; staging sandbox | Sandbox initialization, signed webhook, provider-side settlement reconciliation, currency/minor-unit checks, idempotency and ledger tests; Shopify OAuth/Vault/disconnect/order tests | **Not proven** — 10 store orders are pending; global revenue ledger has 0 rows. PR #153 now prevents workspace admins from converting user-submitted receipt evidence into collected revenue; only the trusted server-side Paystack path may verify a receipt bound to a live transaction and matching paid store order. Initial head `f0ff561e3bda8a51da514446138750794930a42e` failed two test assertions because the tests still expected the superseded manual-review behavior. The implementation correctly rejected the owner receipt, but test fixtures were corrected in head `7b6797289d6094c0c7e35331bd77db149eb22d2b`; six checks in run `52237189497` are in progress. This is an implementation candidate, not yet exact-head test-passed; no paid revenue is evidenced | Complete exact-head CI, independent review, sandbox tests, and provider settlement reconciliation; reconcile Shopify work separately |
| L-09 | Email and external communications — Messaging security | L-03; independent security review | Suppression-before-send, owner/thread/recipient binding, no-send tests, idempotency, delivery and uncertain-send reconciliation | **Disabled / drift detected** — email auto-sender cron inactive; reply monitor and stale-send reconciliation active. Deployed `velora-email-auto-sender` v22 differs from main source: live source lacks the repository's outbound-safety imports. PR #85 contains mocked route tests; production email remains disabled | Reconcile deployed/source mismatch and exact PR chain; prove no-send behavior; retain auto-send and negotiation disabled |
| L-10 | Migration provenance, RLS and database security — Database security | L-01, L-04 | Reconstruct every applied migration's provenance; production-equivalent restore; catalog/ACL/RLS/SECURITY DEFINER tests; no blind replay | **Blocked** — 154 migrations recorded as applied; only 33 SQL migration files exist on main. All 10 authenticated-executable SECURITY DEFINER functions are postgres-owned. Individual review is complete for this snapshot: `record_sector_source_run` currently accepts caller-supplied terminal status/counts; PR #119 proposes disabling it for API roles (not yet applied in production); both claim RPCs lacked provider-specific permission/adapter/open-status gates and generic submission owner-approval enforcement (current-main PR #148 replaces them); both heartbeat RPCs lacked claimant-user binding (PR #146); both report RPCs accepted caller-supplied receipt reference/HTTPS URL as `receipt_detected` (PR #146 changes this to `receipt_candidate`, never provider-confirmed receipt); PR #153 additionally blocks manual workspace-review promotion of reported revenue receipts and restricts verified receipts to the trusted Paystack live-settlement path; the queue-metrics RPC checks workspace membership; both submission-case sync RPCs scope source rows to the authenticated creator. PR #148 also adds owner-only update triggers to job applications and submission cases. These remediations are in reviewable, CI-passing PRs, not production. The 15 RLS-enabled/no-policy tables showed service_role-only table grants in the inspected catalog; do not add permissive policies merely to silence the INFO lint. Leaked-password protection is disabled. No Supabase staging branches returned | Reconstruct missing provenance; remediate receipt/claimant checks through reviewed migrations; inspect remaining function paths and grants; prepare isolated staging/restore and rollback proof; request explicit approval before production changes |
| L-11 | Edge Function source/version parity — Runtime engineering | L-01, L-03, L-07, L-08, L-09 | Compare every deployed function version and source bundle with repository source; verify auth, runtime, outbound destinations and cron callers | **Partial audit only** — 72/72 functions reported active. Sampled: source verifier v22 and Paystack webhook v18 index.ts matched main; scheduled preparer v16 and CanadaBuys official reconciler v2 index.ts matched, but their helper files were not yet compared. Email sender v22 differed; global source connector v5 and CanadaBuys CSV connector v5 were absent from main. The active global connector, CanadaBuys CSV connector, FreeTender, Nigeria OCDS and South Africa eTenders samples did not contain the proposed source-rights preflight. | Complete all-72 parity and execution-path matrix; incorporate restored source code and rights gates through reviewed PRs; no deployment until release gates pass |
| L-12 | Cron reliability and performance — SRE + database engineering | L-11; staging | Root-cause startup and statement timeouts; representative EXPLAIN ANALYZE/BUFFERS and concurrency tests; sustained reliability window and alerting | **Blocked** — last 24h: 3,490 runs, 2,891 successes, 599 failures (17.16%); 588 startup timeouts and 11 statement timeouts. Postgres logs confirm 30–60s statement cancellations in source-registry verification and opportunity-review enqueue, plus long PostgREST 500/504 requests (30–140s origin time) across source-registry and sector-opportunity paths. `pg_stat_statements` (stats reset 2026-12-15 11:07 UTC, therefore not a 24h window) shows `velora_sync_sector_opportunities_to_revenue_pipeline()` 721 calls, 10.9s mean and 91.8s max; multiple sector-opportunity PostgREST scans average 0.2–2.2s and peak around 7.8s. This establishes database workload/contention as a contributor, but not the root cause of the 588 distributed Edge startup timeouts. No staging environment exists; no performance change was applied | Build isolated PostgreSQL 17 performance fixture with representative 63k+ opportunity rows; run EXPLAIN ANALYZE/BUFFERS and concurrency against the revenue-sync and review/source-verification paths; separately correlate Edge startup timeouts with Supabase runtime/platform logs before changing schedules or compute |
| L-13 | Vercel projects and release deployment — DevOps | Exact approved source SHA; deployment quota availability | One authoritative project; verified repository link, domain routing, exact-SHA production deployment, logs and public/authenticated smoke tests | **Blocked** — both Vercel projects point to the same repository. `velora-intelligence-site` owns `velora-intelligence-site.vercel.app`; latest production SHA observed `398e42691f027185ced2f5f8c647f3a1f3145efc`. `velora-intelligence-site-org` latest production SHA `84541f42034e5f29eb27728ef2c71fb09a50d85a`. Both are behind main; both report Hobby daily deployment quota exhaustion | Confirm one authoritative project and retain domain there; stop duplicate triggers; wait for quota reset or obtain separate cost approval; deploy only after gates and explicit approval |
| L-14 | Backup, staging, rollback and recovery — Database/SRE | L-10, L-13 | Production-equivalent isolated restore; rehearsed migrations; backup restore, rollback and incident recovery evidence | **Not demonstrated** — no Supabase development branches were returned; no restore/rollback evidence was established in this audit | Establish a no-cost/approved isolated staging path; rehearse and record restore, migration and rollback before requesting release approval |
| L-15 | Final independent review and release authorization — Security reviewer + owner | L-02 through L-14 | Written independent review; all release gates pass; exact deployment/migration/function plan and approvals recorded | **Not ready** | Obtain independent security review, source-owner approvals, infrastructure validation and separate owner approvals for each prohibited production action |

## Full open-PR disposition snapshot

**Inventory:** 53 open PRs at this refresh. This is a disposition snapshot, not merge authorization. Every merge still requires dependency reconciliation, exact-head CI, independent review where security-sensitive, and owner approval. No PR was merged.

| PR | Classification | Dependency / disposition | Exact-head evidence / next action |
|---:|---|---|---|
| #145 | Merge candidate after review | Main-based documentation ledger; current authoritative release record | Head `a5002f0fa4f1820cd24e2ca288c7b723a28cd7a2`; source validation passed run `52169258769` |
| #150 | Merge candidate after independent review | Main-based isolated pinned HTTPS transport; no active connector wiring | Head `066b6938b3b83fea843f808ffd4bded7f8ecaa5f`; all five jobs passed run `52167581623`; public egress and independent review outstanding |
| #119 | Needs independent security review | Main-based source-rights root; parent of #149 and source importer follow-ons | Current head `fc2fb4c7b31c89ac1c7475ccbd3f3348c28a62b7`; exact-head source validation, permission-boundary and action approval/audit tests passed runs `52168466803`, `52168466761`, `52168466754` |
| #148 | Needs exact-head CI and independent security review | Main-based replacement for stale #91; provider-bound claims, server-only route/adapter attestations and atomic owner approval | Latest head `7a7477cf0c4d32235f7e5b24d13eb1ebd28835f7`; source validation run `52237440601` queued; previous head `975af426a94385b4268382afc8ff378e01f874bd` passed all five jobs in `52237007420` |
| #149 | Stacked dependency / needs rebase | Atomic source reservation follow-on to #119; must follow #119 | Current head `53e8d9bbea4e8556c7fedfa642309a4a748f118d`; source validation passed run `52236463939`; branch is 16 commits ahead and 2 behind current #119 head |
| #151 | Stacked dependency / needs rebase | Permitted-field alignment after #149; Grants.gov and source verifier | Current head `ed99a811a518c9ff1de54c2a7e5aa25dc19ec7d6`; no exact-head CI run; branch is 10 commits ahead and 3 behind current #149 head |
| #152 | Stacked dependency / needs rebase | Read-only Grants.gov status identity evaluator after #151 | Head `5ae9222dcdf64c3e1948c77645436a350886994a`; all five exact-head jobs passed run `52234977924`; branch is 7 commits ahead and 3 behind current #151 head |
| #146 | Needs independent security review | Main-based receipt-candidate integrity and claimant-bound heartbeat correction | Head `8d6042db1423d1ed3c499e61b72ed212ab46c4c9`; all five jobs passed run `52167139662` (PostgreSQL migration, OAuth E2E, source validation, Vault runtime and migration); browser-worker validation passed run `52167139676` |\n| #153 | Needs exact-head CI and independent payment-security review | Main-based revenue receipt integrity; closes the gap where a different admin could self-certify user-submitted payment evidence | Current head `7b6797289d6094c0c7e35331bd77db149eb22d2b`; all five CI jobs passed in run `52237189497`; only live Paystack transaction plus matching paid order may be verified |
| #144 | Stacked dependency | IANA drift monitor on #128; must be reconciled after its parent stack | Head `40f05df9d62cbc8b5c73d461339d2eaa76cbd090`; source validation passed run `52163067422` |
| #128 | Stacked dependency / needs repair | CanadaBuys, global connector and pinned transport integration; base is stale/diverged from #119 | Current head `cda8076cdc4a9579eac5f006fedc6ce41874c126`; no current exact-head CI on the non-main base; rebase and consume #150 transport instead of duplicating it |
| #124 | Stacked dependency / needs repair | CanadaBuys and opportunity verifier rights gate on an older #119 base | Head `53c5b607f43ac10342e5187d6750ca6eb7e3c830`; rebase onto current #119 and reconcile with #128 |
| #123 | Stacked dependency / needs repair | Five additional scheduled importers on an older #119 base | Head `92748eed7a64039395eea6ebe3b46fe2c6f33a9e`; rebase and compare against #119/#149/#151 to avoid duplicate gates |
| #138 | Stacked dependency | CanadaBuys URL-identity contract tests on #128 | Head `5b60c916ee49cdbbd7d211d5755979996f520f3a`; no exact-head CI on non-main base; preserve tests when rebasing |
| #141 | Stacked dependency | CanadaBuys fail-closed gate tests on #138 | Head `e13e4e058eca9d73d1e48617e19e0583fc5646fe`; no exact-head CI on non-main base |
| #139 | Stacked dependency | Attestation run-ID binding regression branch on #122 | Head `42b632d57b3e60db8cfa024bae35e1e103d000e3`; canonical-chain selection and exact-head PostgreSQL tests required |
| #143 | Stacked dependency | TED finalizer atomicity tests on #122 | Head `a01ac775f73604eb0e7a5ae941a4b90b1713b8e9`; integrate into one attestation test chain |
| #142 | Stacked dependency | Successful-run immutability tests on #139 | Head `662db78f902e83f3d6c29f3363a81166c107f02c`; resolve with #140/#132 rather than merging sibling fixes |
| #140 | Stacked dependency | Restore successful attested-run immutability on #122 | Head `a20d26efe541665d48f38a067eac834683cd22e3`; consolidate with #131/#132/#139 |
| #134 | Stacked dependency | Fresh non-future attestation vectors on #133 | Head `cee319eb339696ee7597f40c6e1793603b45f033`; preserve vectors in canonical attestation chain |
| #136 | Stacked dependency | Apply run-ID binding to second importer wrapper on #135 | Head `c768c333949d040f2005019500466624b77d9891`; merge only after both wrappers and tests are unified |
| #135 | Stacked dependency | Initial signed-run ID binding on #122 lineage | Head `24e0f6197e02d6f26dd89f92318305ca359dd721`; reconcile with #136/#139 |
| #122 | Stacked dependency | TED and World Bank signed evidence integration after #134 | Head `c35a41da06d003ebef31fa66c6b9b65eda6a047c`; V1 manifest integration is not yet proof of V2 fingerprint persistence |
| #121 | Stacked dependency / needs repair | Run-bound HMAC source evidence on #130 lineage | Head `040275d415937c89c580bea1e322e4d3db9d9ef1`; consolidate all follow-ons before independent review |
| #133 | Stacked dependency | Deterministic/fresh test vectors on #132 | Head `f40dc842c2d1f3ed01dd61862054bfc19cd8a729`; incorporate into canonical test chain |
| #132 | Stacked dependency | Successful source-run immutability on #131 | Head `747d2a6fabdfdfbdba6350a1e910ace5ea334a7a`; reconcile trigger ordering and INSERT/UPDATE guards |
| #131 | Stacked dependency | INSERT success guard on #121 | Head `de1d447dadb60a4e5a50f3bbf25163b50911348a`; incorporate with run-ID and immutability fixes |
| #130 | Stacked dependency | Exact World Bank registry endpoint identity on #106 | Head `cffb3ea5362cfe74815a9efae3daefe2676bf2e0`; verify exact production row identity and source terms |
| #106 | Stacked dependency / needs repair | Source inventory and provenance safeguards on older global coverage base | Head `de5d334224a46c5f5534a350a06d82d93bc9c405`; rebase and reconcile against current source registry inventory |
| #127 | Stacked dependency | Isolated recovered-framework migration contract tests on #126 | Head `9baf33bcb5828689e419f22ef22413d85e79b41e`; tests do not authorize replay of historical DDL |
| #126 | Stacked dependency | Recovered framework schema contracts on #125 | Head `db4584d6e0691c68e9b9cd42a0b33ba48a8ed6e`; documentation/test support only |
| #125 | Merge candidate after review | Main-based recovered-framework integration assessment | Head `621b874a0c4f9f3d8d3635f8813d83b2b4c0d736`; preserve as assessment, not schema replay approval |
| #129 | Stacked dependency | DDL provenance gap documentation on #127 | Head `15d55bb07e30664aae8ffa7c4a4ce629d65c8265`; supports migration reconstruction |
| #101 | Needs repair | Main-based global official funding source directory | Head `3156941451a4230efac1381e706b94f042d1c8a3`; directory entries remain unverified until publisher evidence/rights exist |
| #102 | Stacked dependency / needs repair | Global coverage framework on #101 | Head `1738dd2fc6e92615d01315659a19f97127f21d1d`; reconcile 4,233 live coverage rows with real evidence; do not present catalogue as working coverage |
| #115 | Merge candidate after security review | Main-based source-registry reactivation guard | Head `28002f8e9c2b6b87f9821693996a5e34a138feb7`; source validation and permission-boundary tests passed runs `52023060022`, `52023059920`; reconcile overlap with #119 |
| #116 | Merge candidate after security review | Main-based manual discovery checks excluded from trusted source health | Head `d800545fef994058a79261f80f7057e6164934a4`; source validation and action-audit tests passed runs `52023761483`, `52023761453` |
| #117 | Merge candidate after security review | Main-based user-triggered imports excluded from trusted source health | Head `bffef0372cfe8a23aa52b011cf03bd01afad06f9`; source validation and action-audit tests passed runs `52025841915`, `52025842014` |
| #114 | Merge candidate after security review | Main-based restriction of private UK procurement worker RPC execution | Head `c0131fb1047cff01cb5176823a79610878b251ed`; source validation passed run `52019647343`; verify intended service-role callers before merge |
| #118 | Merge candidate after security review | Main-based append-only global discovery run history | Head `f9c808069762d3712f2e701ba0dcfd67cccea43a`; source validation and append-only tests passed runs `52026339203`, `52026339351` |
| #90 | Needs repair / overlapping | Older remote-feed rights gate; overlaps scheduled rights work in #119 and site-health origin fix in #82, but has a distinct manual remote-source helper | Head `68d66b34eca90b8b7ad31611b658c0f3ebbb9a51`; rebase, port any unique manual-source helper, then disposition duplicates |
| #87 | Needs repair / rebase | Grants.gov read-only current-status verifier on old main | Head `ffa83cac70d562357600a8200ba3a3957e0afbd2`; align with #151's approved field scopes and prove provider status semantics |
| #88 | Needs repair / rebase | Truthful application preparation provider/persistence hardening on old main | Head `4214a8d0cffbdf0ea4f56c17e88d1dea8399297e`; reconcile with #148 and current 2,107-job deferred queue |
| #91 | Superseded replacement | Stale autonomous-application authorization branch; current-main replacement is #148 | Head `06ef5563907060a45615919810d1c5cade6c6f22`; do not merge alongside #148; preserve history until #148 review |
| #104 | Superseded replacement | Stale receipt self-certification fix; current-main replacement is #146 | Head `b4032d8a6fde3c3a3e29f75808f61d504221c09b`; old branch CI passed but fixture omitted production handoff trigger; do not merge alongside #146 |
| #64 | Merge candidate after review | Main-based current-status verifier contract documentation | Head `af92b5c973fec14f5e8dcd6934a6d3d5cd094450`; contract only, not implementation or current-status evidence |
| #7 | Blocked by environment/security review | Windows Playwright desktop agent | Head `1df78b2861c3dbe85fcea07df7dbe343b4daf110`; requires Windows runtime testing, permission review and proof it does not bypass platform human steps |
| #100 | Merge candidate after integration review | Main-based platform connection source/OAuth return-path restoration | Head `0857c0abd5c66fed3ceff5f8c4e71670f7e43a81`; source validation passed run `51915505593`; verify provider callbacks/scopes in sandbox |
| #82 | Blocked by external approval | Main-based GitHub Pages health-check origin correction | Head `de7fbf503e928fcb798e774c2a1bc12af1b3d920`; workflow result `action_required` (run `51867125678`); obtain required GitHub approval |
| #98 | Blocked by provider sandbox / review | Paystack provider-confirmed revenue integration | Head `d0c0bc65d0f408d1f8982cb8b36f7977f42a7d83`; source validation passed run `51911743879`; sandbox settlement and webhook reconciliation still required |
| #85 | Merge candidate after security review | Main-based outbound email no-send route regression tests | Head `f60cf748b0a73338d5c86b88bbe646872cf4fa25`; source validation passed run `51913233232`; production sending remains disabled |
| #96 | Merge candidate after source-rights review | Main-based CanadaBuys inconclusive-deadline preservation | Head `43471b8ce5a80095fba16934b48746d100bf9969`; source validation passed run `51909174293`; reconcile with the CanadaBuys stack |
| #16 | Documentation / needs refresh | Phase B–D revenue operations blueprint | Head `3cdf7d087b25586b4610e6001d22b28f07460f88`; reconcile its plan against the current completion ledger; not an implementation PR |

**Closed superseded PR:** #147 was closed after its unique CanadaBuys negative tests and stronger pre-fetch gate-order assertions were ported into #128. Its branch/history is preserved.

## PR dependency observations

The initial open-PR search returned **45** existing engineering PRs, not the 44 stated in the directive. This ledger was subsequently opened as PR #145, bringing the current open count to **47** (45 existing engineering PRs plus this documentation PR and PR #146).

Known high-priority chains and overlaps:

- Source-rights chain: #119 is the main-based parent; latest exact-head source validation and public-schema permission tests passed. #123/#124 and cumulative #128 carry follow-on importer/CanadaBuys work. #138 and #141 are CanadaBuys adapter/test follow-ons. #144 adds IANA drift monitoring on the #128 branch.
- Current branch comparisons show divergence in the source-rights/CanadaBuys stack: PR #128's head `e6a9319b2aae1795cb117a732ffaad150efdb698` compared with PR #119's head `c685424982f308aa7f8f2bfa50b70f9e87162b44` is diverged (120 commits ahead, 4 behind); PR #144's head `d2bd4caeaaeee0d492215debbd340a4ec091ee3b` compared with PR #128's current head is diverged (19 ahead, 15 behind). These comparisons require ancestry/diff review before any merge.
- Receipt integrity: PR #104 is stale/divergent; PR #146 is a current-main replacement candidate with receipt-candidate persistence, authenticated direct-write guards and owner-bound heartbeats. Do not merge #104 and #146 as parallel fixes.
- Attestation stack: #121/#122 and follow-ons #131–136, #139, #140, #142 and #143 overlap around signed manifests, run-ID binding, success-on-insert and success immutability, deterministic vectors and finalizer atomicity. Do not merge siblings indiscriminately; select a canonical tested chain.
- Recovered framework: #125–129 document and test schema recovery/provenance. This work does not establish that historical production DDL can be replayed.
- Outbound email: #85 adds mocked route tests; #100 restores platform connection source; production sender remains disabled and live source parity is unresolved.
- Revenue: #98 contains Paystack/provider-confirmed receipt work; it remains unmerged and no production revenue was found.
- Other main-based security work includes #114, #115, #117 and #118; each needs its own caller/tenant/CI review. PR #147 is a focused CanadaBuys registry alignment branch stacked on the source-rights work. PR #148 is a current-main application authorization replacement for stale PR #91, but its latest head `36c6ea40ea135dc45d155542ebf5b7b509ad9748` is non-mergeable and has no exact-head workflow run. PR #150 current-main head `066b6938b3b83fea843f808ffd4bded7f8ecaa5f` passed all five workflows (run `52167581623`), including strict destination policy, DNS-pinned HTTPS timeout/cancellation/late-completion tests, integration boundaries and a local-fixture Supabase Edge Runtime probe. It is not wired into active source connectors and does not prove production public egress or DNS behavior.

This is a partial dependency map, not the final disposition of all 45 PRs. The full per-PR owner, exact diff, exact-head CI, independent review and supersession register for the 45 original engineering PRs plus six newer PRs remains L-02.

## CI and engineering correction register

| Commit / run | Result | Finding |
|---|---|---|
| Main `033a7a1aa02f474b555f5ce4ab7731b62be5668a` | Pages deploy, health and source validation passed; both Vercel checks failed | Vercel deployment rate limit; no current-main Vercel production deployment |
| PR #119 head `c685424982f308aa7f8f2bfa50b70f9e87162b44`, run `52151182338` | Source validation passed | Does not replace independent security review or staging |
| PR #128 head `e6a9319b2aae1795cb117a732ffaad150efdb698`, run `52161271774` | In progress at snapshot | Re-check exact-head result before disposition |
| PR #144 initial head `0830fd4dc3a24d226a2501a50382a83ed81475be`, run `52160253416` | Source validation failed; five other jobs passed | Parser incorrectly double-escaped footnote regex; valid `192.0.0.0/24 [2]` rejected |
| Parser repair `0b397b6be31b482c1ee23b22853df955e83f4b12` | Committed to existing PR #144 branch | Corrected footnote regex to remove a valid trailing footnote marker |
| PR #144 current head `d2bd4caeaaeee0d492215debbd340a4ec091ee3b`, runs `52161019238` and `52161019178` | IANA monitor passed; source validation passed | Vercel checks remain blocked by quota; independent review and production egress validation remain outstanding |

## Release boundaries

Until separately approved, do not merge PRs, apply production migrations, deploy or activate production Edge Functions, change cron activation, promote Vercel production deployments, enable live email/negotiation, submit live applications, sign contracts, make legal declarations, spend money, purchase domains, or upgrade paid plans.

## Release decision

**NOT READY.** The live platform has substantial existing capability, but source rights, attestation, deployed-source parity, opportunity freshness, application scheduling, payment evidence, email safeguards, migration provenance, staging recovery, cron reliability and Vercel current-main deployment are not all proven. A passing CI run is necessary but not sufficient.

## Update protocol

For every subsequent work session, update this ledger on a reviewable branch with: exact commit SHA, exact-head workflow run IDs and results, PR/base/head dependencies, test evidence, owner, acceptance criterion, status, blocker and next action. Never mark a production action complete from a pushed commit alone.


## Continuation update — 28 December 2026

### Exact-head PR refresh
- PR #145 ledger branch head: `b3bfd503121223b96ebd9444b82119672cd4b595`; exact-head source validation run `52237491912` passed. The file content on this branch was refreshed in a later commit; this entry records the state observed during this continuation.
- PR #146 head `8d6042db1423d1ed3c499e61b72ed212ab46c4c9`: workflow `52167139662` and browser-worker validation `52167139676` passed.
- PR #153 head `7b6797289d6094c0c7e35331bd77db149eb22d2b`: workflow `52237189497` passed. The tests now enforce provider-confirmed settlement; user-supplied references/admin review cannot promote revenue receipts.
- PR #148 head `7a7477cf0c4d32235f7e5b24d13eb1ebd28835f7`: workflow `52237440601` failed only in the PostgreSQL provider-authorization integration test. The failure was `permission denied for table automation_jobs` while the test's isolated `service_role` fixture released its synthetic queue row after trusted attestation. Source validation, Shopify OAuth E2E, Vault runtime and Shopify migration jobs passed.
- Corrected the isolated test fixture by granting its synthetic `service_role` SELECT/UPDATE on `public.automation_jobs`; commit `049dc266eadb21114fd542b9b3e553014cd7b10d` on the existing PR #148 branch. This does not change production grants or apply a production migration. Exact-head CI for this repair had not yet appeared at the time of this ledger update; do not treat it as verified until a workflow run completes.
- PR #119 head `fc2fb4c7b31c89ac1c7475ccbd3f3348c28a62b7`: workflow `52168466803` passed.
- PR #149 head `53e8d9bbea4e8556c7fedfa642309a4a748f118d`: workflow `52236463939` passed, but source-rights stack ancestry is divergent and needs explicit reconciliation.
- PR #151 head `ed99a811a518c9ff1de54c2a7e5aa25dc19ec7d6`: no exact-head workflow run was found in this refresh.
- PR #152 head `5ae9222dcdf64c3e1948c77645436a350886994a`: workflow `52234977924` passed, but it remains stacked on #151 and must not be merged ahead of an unverified base.

### Open blockers and release boundary
- PR #148 is draft and requires independent security review. Its trusted provider verifier/attestation issuer is not yet proven to exist as a production-capable service; the UI route entry points have intentionally been changed to avoid self-attestation.
- PR #119 → #149 → #151 → #152 remains a dependent source-rights stack. Do not merge the child PRs until ancestry, exact-head CI, and review are reconciled.
- PR #153 and #146 have passing CI but remain unmerged pending independent review.
- No production migration, deployment, function activation, live application, email, payment, paid upgrade, or PR merge was performed. Production remains **NOT READY**.


## Exact-head CI follow-up — 28 December 2026
- PR #148 current head advanced to `a8fe5fae445f1a680f9defd954010b2a64b92840`; workflow run `52238691855` completed successfully with all five jobs passing: PostgreSQL migration/integration tests, source validation, Shopify migration, Shopify Vault runtime, and Shopify OAuth E2E. This exact-head run includes the isolated fixture-only `service_role` queue grant correction from commit `049dc266eadb21114fd542b9b3e553014cd7b10d`.
- PR #145 ledger branch head `e7946b116cbe727dd5493e6d0a8db787b1ad103e`; workflow run `52238717549` completed successfully.
- PR #148 remains draft and unmerged. CI does not establish the existence of a production-capable trusted provider-attestation issuance workflow or substitute for independent security review. No production migration, deployment, queue mutation, or live submission was performed.


## Additional security candidate verification — 28 December 2026
- PR #150 pinned HTTPS transport candidate head `066b6938b3b83fea843f808ffd4bded7f8ecaa5f`: workflow run `52167581623` passed all five jobs, including strict destination policy tests, DNS-pinned transport type-checks, timeout/cancellation/late-completion tests, integration-boundary tests and a Supabase Edge Runtime local-TLS-fixture probe.
- PR #150 remains draft. Its Edge Runtime probe uses an injected connector mapped to a local TLS fixture; it does not prove direct public-IP socket pinning, production DNS resolver behavior, or public egress from the production Supabase project. The transport is not yet wired into active source connectors in this PR. Independent security review and controlled staging validation remain mandatory.
- PR #144 IANA registry drift monitor head `40f05df9d62cbc8b5c73d461339d2eaa76cbd090` passed run `52163067422`, but its base is `fix/canadabuys-production-registry-alignment`, not `main`; it remains a stacked draft requiring ancestry reconciliation.
- PRs #143, #141, #140 and #139 have passing recorded CI on their current heads but remain draft/stacked; PR #142 and #138 report mergeability false. Passing CI on a stacked branch is not merge authorization.
- PR #148 exact-head verification is recorded above: head `a8fe5fae445f1a680f9defd954010b2a64b92840`, run `52238691855`, 5/5 passed. PR #145 ledger head `e7946b116cbe727dd5493e6d0a8db787b1ad103e`, run `52238717549`, passed.


## Exact-head continuation verification — 28 December 2026
- PR #148 current head `3acd06b8b2d9229943e2c313065ad635d21222f0`: workflow run `52238912649` completed successfully; the returned job list confirms all five jobs passed: PostgreSQL migration/integration tests, source validation, Shopify migration, Shopify OAuth E2E and Shopify Vault runtime. This supersedes the earlier #148 head `a8fe5fae445f1a680f9defd954010b2a64b92840` for current-head CI evidence.
- PR #145 ledger branch current head `f1a0d803cfb779cd76c11ed95e91a90232cede69`: workflow run `52238934062` completed successfully; all five jobs passed, including PostgreSQL migration/integration tests and source validation.
- PR #148 diff explicitly disables the browser-console route-verification action and labels user-entered URLs as unverified candidates. Repository search and the reviewed PR diff did not identify a production-capable trusted provider-attestation issuer. The PR itself states that trusted server-side verification is required. Therefore route/adapter issuance remains a genuine implementation blocker, not a CI failure; do not restore browser-side self-attestation or fabricate provider evidence.
- PR #151 still has no pull-request workflow run associated with its exact head `ed99a811a518c9ff1de54c2a7e5aa25dc19ec7d6` in this refresh. PR #149 run `52236463939` and PR #152 run `52234977924` remain successful on their recorded heads, but their dependent branch ancestry still requires explicit reconciliation before merge.
- PR #150 remains on head `066b6938b3b83fea843f808ffd4bded7f8ecaa5f`, with prior five-job success `52167581623`; its documented public-DNS/public-egress validation and independent security review remain outstanding.
- No PR was merged; no production migration, deployment, live queue mutation, application submission, email, payment, paid upgrade or other production action was performed. Release decision remains **NOT READY**.


## Exact-head continuation and live operations refresh — 28 December 2026 (06:31 UTC)

### Source-rights branch synchronization
- PR #119 remains open on head `fc2fb4c7b31c89ac1c7475ccbd3f3348c28a62b7`; all seven exact-head checks passed. It is mergeable and still requires the requested independent security review.
- PR #149 remains open on head `53e8d9bbea4e8556c7fedfa642309a4a748f118d`; all six reported checks passed, including the PostgreSQL 17 atomic-reservation/concurrency test. It is mergeable and remains dependent on #119. Its two-commit history divergence from #119 consists of workflow-filter changes with no net file difference in the compared tree; preserve dependency order.
- The old PR #151 was closed as superseded after preserving its four source-scope files in replacement PR #154. PR #154 is based directly on the latest #149 head, exactly four commits ahead and zero behind, and passed all five CI jobs in run `52239880344`. It is open for independent review; its exact head is `6f9178cef0d7a9ac215eae4b2b500ba1f9a289f9`.
- PR #152 remains a read-only evaluator prototype stacked on the now-closed #151 branch. Replacement PR #155 was created on top of #154 with the same pure evaluator and tests; its exact head `effc152d15f50b5204e049690887061226156726` had a queued workflow run at this snapshot. Keep both prototypes draft/unmerged until #155 exact-head CI and review complete; close #152 only after that evidence is confirmed.

### Application and revenue security
- PR #146 exact head `8d6042db1423d1ed3c499e61b72ed212ab46c4c9`: all six current check runs passed, including PostgreSQL receipt-candidate integrity and browser extension/queue validation. It remains unmerged pending independent security review.
- PR #148 exact head `1df41143908d35af80eb3832736cea47274eb31e`: all five jobs passed in run `52239577029`. Added upper bounds so future-dated source-open, adapter-test and provider-permission timestamps are rejected in both job and generic submission claim paths; PostgreSQL regression fixtures cover each future-dated evidence case. It remains draft because no production-capable trusted provider-attestation issuer is included and the migration invalidates legacy route/adapter attestations.
- PR #153 exact head `7b6797289d6094c0c7e35331bd77db149eb22d2b`: all six check runs passed. Owner-submitted payment evidence remains reported; verified receipts require trusted Paystack live-transaction evidence bound to a matching paid order. It remains unmerged pending independent review and staged rollout.

### Read-only production metrics
- `job_applications`: 3,272 total; 275 Ready for review; 2 route-verified; 0 adapter-verified; 0 marked Submitted; 0 with submitted_at; 0 in-flight or uncertain attempts.
- `application_preparation_jobs`: 2,107 queued and 252 ready. One profile has automation enabled/online, but 0 profiles have auto-submit enabled. No jobs were requeued or worker schedules enabled.
- `sector_opportunities` current-status buckets: 63,535 unverified; 932 verified_open; 79 verified_not_open; 1 verified (non-open state). No status was promoted by this audit.
- `velora_submission_cases`: one human_checkpoint case. `global_revenue_ledger`: zero rows. The source reservation table and `velora_reserve_source_ingestion` RPC are still absent from production; PR #149 has not been applied.

### Cron reliability observation
- The rolling 24-hour `cron.job_run_details` aggregate returned 3,489 runs: 2,890 succeeded and 599 failed; 588 failures were `job startup timeout`, with the observed failure window from 2026-12-27 11:16 UTC through 16:57 UTC. The remaining 11 failures were not startup timeouts.
- The latest sampled scheduled invocations on 2026-12-28 around 06:30–06:31 UTC were succeeding. This is evidence of a historical clustered startup-timeout incident with apparent recovery, not proof of root cause. Do not increase statement/request timeouts or alter cron schedules solely on this observation; correlate with Supabase platform/runtime logs and inspect worker/process pressure in a controlled environment first.

### Deployment and release boundary
- Vercel primary project `velora-intelligence-site` still reports `live:false`; its latest deployment is `CANCELED`. SSO protection remains enabled for non-custom domains. No new deployment or promotion was attempted.
- No production migration, Edge Function deployment, cron change, queue mutation, live submission, external email, payment request, paid upgrade or PR merge was performed. Release remains **NOT READY** pending independent review, branch dependency sequence, trusted provider verification, staged migration/rollback evidence and a successful exact-SHA production deployment.


### Follow-up correction — exact-head verification and superseded stacks
- PR #155 exact head `effc152d15f50b5204e049690887061226156726` passed all five workflow jobs in run `52240262599`; it remains a draft, read-only evaluator prototype. The superseded PR #152 was closed after preserving its pure evaluator and tests in #155.
- PR #151 was closed as superseded by PR #154. The synchronized #154 branch contains the four source-scope files, is based on the latest #149 head with zero divergence, and passed all five jobs in run `52239880344`.
- This completion-ledger refresh itself, PR #145 head `096974009631b9f910b2b2df6b44b39b5d0fcbdc`, passed all five jobs in run `52240359581`.
- These branch consolidations remove stale review targets only; they do not authorize production migrations, source activation, provider attestation, submissions, payments or deployment.

## Continuation verification — 28 December 2026 (current-head refresh)
- PR #145 ledger current head `c5b59b20bee89093e39a5d90c9b3c7dd7686d55a`: run `52240527020` completed with all five jobs successful (source validation, PostgreSQL migration tests, Shopify migration, Shopify Vault runtime and Shopify OAuth E2E).
- PR #148 current head `1df41143908d35af80eb3832736cea47274eb31e`: run `52239577029` completed with all five jobs successful. This supersedes prior #148 head evidence. It remains draft and must stay unmerged until independent security review and a production-capable trusted route/adapter attestation issuer are demonstrated.
- PR #154 current head `6f9178cef0d7a9ac215eae4b2b500ba1f9a289f9`: run `52239880344` completed with all five jobs successful. This is the rebased Grants.gov field-scope alignment successor to #151; #151 is superseded/closed. Keep #154 as the current review target.
- PR #155 current head `effc152d15f50b5204e049690887061226156726`: run `52240262599` completed with all five jobs successful. It is a read-only Grants.gov identity/status evaluator prototype, remains draft, and is not production status verification or authorization to activate source ingestion.
- PR #146 runs `52167139662` and `52167139676` passed; PR #153 run `52237189497` passed; PR #149 run `52236463939` passed; PR #150 run `52167581623` passed; PR #119 runs `52168466803`, `52168466754` and `52168466761` passed. These are evidence for the recorded heads only; all security review, staging, ancestry and production safeguards remain in force.
- PR #154/#155 base/head comparison was refreshed separately; do not merge a child based only on a green CI badge. Confirm exact base ancestry, independent review and ordered release dependencies before any merge.
- No production migration, deployment, Edge Function activation, cron change, queue mutation, application submission, external email, payment, paid upgrade or PR merge was performed. Release remains **NOT READY**.


## Ledger exact-head CI completion — 28 December 2026
- Ledger branch head `ceb9167ded4bc9921f8c0c5c9f2de800cbc4fc90` completed workflow run `52251715438` successfully; all five jobs passed: source validation, PostgreSQL migration tests, Shopify migration, Shopify Vault runtime, and Shopify OAuth end-to-end callback/Vault persistence checks.
- This verifies the documentation commit's CI only. It does not merge the PR, authorize any dependent PR, or change the NOT READY production decision.


## Provider-attestation provenance review — 28 December 2026 (09:08 UTC)
- PR #148 current head at review: `a94b4e6d433aee66739163c826970a09c4b06bdf`. Exact-head workflow run `52252850955` passed all five jobs; separate browser-worker run `52252850871` passed its single job.
- The current migration's `private.guard_application_provider_attestations()` rejects writes from `anon` and `authenticated`, but does not reject `service_role`. The PR's PostgreSQL fixture explicitly switches to `service_role` and directly updates protected route/adapter fields with JSON evidence; the trigger accepts those writes. This demonstrates that authenticated users cannot self-attest, but does not establish provider evidence provenance.
- The reviewed repository has no provider-specific trusted verifier/issuer that independently verifies provider permission and adapter test results before issuing attestations. The `velora-automation-approval` Edge Function only handles owner/admin approval of queued automation jobs; it is not a provider verifier.
- A second review comment was posted on PR #148 (GitHub comment `8143805213`) requesting a narrowly authorized issuer, a control preventing generic service-role writers/direct REST writes from minting attestations, provenance/expiry/revocation and exact provider+URL binding, and negative tests. Keep #148 draft/unmerged and all claim queues fail-closed until these requirements are satisfied.
- Exact-head workflow checks were refreshed: PR #145 head `58fbeb1990162098881abb6e8f3941dbd1a73f69`, run `52251969739`, all five jobs passed; PR #154 head `6f9178cef0d7a9ac215eae4b2b500ba1f9a289f9`, run `52239880344`, all five passed; PR #155 head `effc152d15f50b5204e049690887061226156726`, run `52240262599`, all five passed; PR #146 head `8d6042db1423d1ed3c499e61b72ed212ab46c4c9`, run `52167139662`, all five passed plus browser-worker run `52167139676`; PR #153 head `7b6797289d6094c0c7e35331bd77db149eb22d2b`, run `52237189497`, all five passed; PR #149 head `53e8d9bbea4e8556c7fedfa642309a4a748f118d`, run `52236463939`, all five passed; PR #150 head `066b6938b3b83fea843f808ffd4bded7f8ecaa5f`, run `52167581623`, all five passed.
- These CI results do not authorize merges, staging/production migrations, deployments, source activation, application submission or payment actions. No production state was changed. Release remains **NOT READY**.


## CI, source-rights, deployment and cron revalidation — 28 December 2026 (08:15 UTC)
### Exact-head CI
- PR #145 ledger head `e350c66a2f4b87d61307e09df4204f8f6a281c38`: workflow run `52253962973` completed successfully; all five jobs passed (PostgreSQL migration tests, source validation, Shopify migration, Vault runtime and OAuth E2E). The two Vercel status checks still report failure associated with the account build-rate limit.
- Rechecked the recorded exact heads for #148 (`a94b4e6d433aee66739163c826970a09c4b06bdf`), #154 (`6f9178cef0d7a9ac215eae4b2b500ba1f9a289f9`), #155 (`effc152d15f50b5204e049690887061226156726`), #146 (`8d6042db1423d1ed3c499e61b72ed212ab46c4c9`), #153 (`7b6797289d6094c0c7e35331bd77db149eb22d2b`), #149 (`53e8d9bbea4e8556c7fedfa642309a4a748f118d`), #150 (`066b6938b3b83fea843f808ffd4bded7f8ecaa5f`) and #119 (`fc2fb4c7b31c89ac1c7475ccbd3f3348c28a62b7`). Their previously recorded successful workflow runs remain associated with those exact SHAs; no newer PR head was reported by the PR API during this refresh. #148's recorded source-validation workflow passed 5/5 and browser-worker workflow passed 1/1; #146's source-validation workflow passed 5/5 and browser-worker workflow passed 1/1. #119 has three recorded successful workflows.
### Source-rights dependency correction
- Fresh GitHub compare of #119 head to #149 head reports `diverged`, 16 commits ahead / 2 behind, merge base `239b89a2f6ccc65093b0585fb34f5c69a017d4d8`. This supersedes earlier ledger language describing the dependency as zero-behind. #149's base branch is #119's branch but at the older merge-base commit. Comment `8143977178` was posted on #149 requesting reconciliation onto the current #119 dependency, preservation of public-schema/source-rights controls, and exact-head migration/concurrency CI.
- #154 remains a clean child of #149 (4 ahead / 0 behind); #155 remains a clean child of #154 (3 ahead / 0 behind). Preserve this order after #149 is reconciled. Do not merge a child based solely on passing CI.
- Read-only inspection of the atomic reservation migration confirms a service-role-only SECURITY DEFINER RPC, a durable per-source reservation, an advisory transaction lock, checks for enabled/healthy public-no-key source status, permitted fields, rate policy, recent health check and refresh interval. CI has migration and concurrency fixtures. Production catalog still requires separate confirmation before any rollout; no migration applied.
### Vercel deployment investigation
- Vercel project `velora-intelligence-site` currently reports `live:false`, latest deployment state `CANCELED`, fixed basic build machine, SSO protection enabled for all deployments except custom domains, and domain `velora-intelligence-site.vercel.app`.
- Latest deployment event log explains the cancellation: the project's Ignored Build Step ran `if [ "$VERCEL_ENV" = "production" ]; then exit 1; else exit 0; fi`; this preview deployment was intentionally skipped with exit code 0. This specific CANCELED state is not a failed build. Separately, GitHub Vercel status checks remain blocked by the Hobby build-rate limit. The project settings were not changed; no plan upgrade, production deployment, promotion, or protection change was attempted.
### Cron reliability recheck
- Read-only 24-hour query returned 2,889 succeeded, 599 failed and one currently running cron execution (3,489 records total). Of the 599 failures, 588 were `job startup timeout` clustered between 2026-12-27 11:16 and 16:57 UTC; the remaining 11 were PostgreSQL statement-timeout failures. The hourly breakdown shows zero failures after the 17:00 UTC hour through the sampled 2026-12-28 08:00 UTC hour. Current scheduled invocations around 08:14–08:15 UTC were succeeding.
- Failures are spread across unrelated Edge Function calls and SQL jobs, consistent with a transient scheduler/platform-wide startup incident rather than one defective cron command; this is a correlation, not a proven root cause. Three recent statement-timeout samples include the opportunity review queue generator and automation/application queue SQL. Do not increase timeouts or alter schedules without query-plan/lock/resource evidence. Supabase unified log schema inspection was unavailable in this read, so platform-level root cause remains unverified.
### Release posture
- The exact-head GitHub Actions validation is green for the ledger commit, but Vercel rate limiting, intentional preview skip configuration, source-rights branch divergence, provider-attestation provenance, independent review and production deployment/smoke-test requirements remain open. Cron startup failures have stopped in the observed window but need sustained monitoring.
- No PR merged, no production migration or function deployment, no cron change, no queue mutation, no external message, no payment, no application submission, no paid upgrade and no change to Vercel project settings was performed. Release remains **NOT READY**.


## Provider-attestation design and current PR refresh — 28 December 2026 (09:24 UTC)

### Application provider trust boundary
- PR #148 current head a94b4e6d433aee66739163c826970a09c4b06bdf; exact-head source-validation run 52252850955 completed successfully, and browser-worker run 52252850871 completed successfully. Both current Vercel status contexts fail because the account is blocked by the Hobby build-rate limit; no paid upgrade was attempted.
- Direct inspection of the current #148 migration and PostgreSQL fixture confirms the ownership guard blocks anon and authenticated changes to route/provider/adapter fields, while the test fixture explicitly uses SET ROLE service_role to write those fields. That fixture is synthetic and does not prove independent provenance. The migration's claim predicates validate JSON shape, provider/URL equality and freshness but do not establish that the provider permission was independently sourced.
- Added documentation-only PR #157, docs: define independent provider attestation trust boundary, head 702875206217c498d4db5405951905902e085dea, stacked on #148. It specifies a distinct non-owner/non-BYPASSRLS attestor principal that cannot be assumed by service_role; database rejection of direct service-role writes; immutable application/provider/URL-bound evidence; official evidence provenance, expiry and append-only revocation; provider-specific fail-closed permission; and required negative PostgreSQL tests and staging rollout. The security-review team was requested on #157.
- PR #157 is documentation only. No trusted issuer, dedicated DB credential, provider permission, adapter attestation, secret, migration, function, queue or production behavior has been implemented or activated. Its workflow search returned no GitHub Actions run; Vercel status contexts fail on the Hobby build-rate limit. Do not claim implementation or readiness from this ADR.
- A follow-up review comment was posted on #148 (comment 8144228770) describing the service-role fixture and requiring the trust boundary to be resolved before approval.

### Source-rights and other exact-head refresh
- PR #156 is the current-preflight replacement for #149's atomic reservation work, based on the current #119 head. Exact head a4895b89124d371dbe4e4aea574bfa8f1826f7bb; workflow run 52255129665 completed successfully. The original #149 remains open as the historical change record; do not merge both. #156 still requires independent review and staging/rollback validation; no production reservation migration or source activation occurred.
- PR #154 head 6f9178cef0d7a9ac215eae4b2b500ba1f9a289f9 and #155 head effc152d15f50b5204e049690887061226156726 retain their recorded five-job successes in runs 52239880344 and 52240262599, respectively. #155 remains a read-only Grants.gov evaluator prototype and is not connected to production verification.
- PR #146 head 8d6042db1423d1ed3c499e61b72ed212ab46c4c9 retains source-validation and browser-worker success (runs 52167139662, 52167139676). PR #153 head 7b6797289d6094c0c7e35331bd77db149eb22d2b retains its five-job source-validation success (run 52237189497). PR #150 head 066b6938b3b83fea843f808ffd4bded7f8ecaa5f retains its five-job success (run 52167581623), but public DNS/egress staging validation and independent review remain outstanding.
- PR #145 ledger head f585a26997ba8d421b28b38afc776ce7dcec0e9e has source-validation workflow run 52255029156 completed successfully. Vercel status contexts remain failed due to the Hobby build-rate limit.
- No PR merged; no production migration, deployment, Edge Function activation, cron change, queue mutation, live application, external email, payment, paid upgrade or work on FuelLinkAI-Project occurred. Production release remains NOT READY.


## Latest exact-head follow-up — 28 December 2026 (09:26 UTC)
- PR #148 advanced again to head cded35d67d6b0aa4a3a70a1e9781a35e9a0015e7. Exact-head workflow run 52256442186 completed all five jobs successfully (PostgreSQL migration/integration, source validation, Shopify migration, Vault runtime and OAuth E2E); browser-worker run 52256442084 also passed. This supersedes the prior #148 head a94b4e6d433aee66739163c826970a09c4b06bdf for CI status. The service-role attestation provenance finding remains unresolved; CI does not close that trust gap.
- PR #157 now targets the exact current #148 head cded35d67d6b0aa4a3a70a1e9781a35e9a0015e7, is mergeable, and has the velora-security-reviewers team requested. It contains one documentation-only commit 702875206217c498d4db5405951905902e085dea. No GitHub Actions workflow run is associated with this docs-only head; both Vercel checks report failure due to the account Hobby build-rate limit. No implementation or production authorization is claimed.
- Ledger PR #145 advanced to head 1c4cfaf1e5f9fb1544fdfe11a649f0730fcaf645. Workflow run 52256625771 was still running at this refresh; its five jobs were queued/in progress. Do not report the new ledger head as CI-passed until the run completes.
- PR #156 current-preflight reservation head a4895b89124d371dbe4e4aea574bfa8f1826f7bb completed all five jobs successfully in run 52255129665. It remains a review candidate only; no production migration or source activation occurred.


## Provider-attestor role contract and live role catalog — 28 December 2026 (09:42 UTC)
- PR #158 adds a disposable PostgreSQL 17 role-boundary test and a CI step. Exact head `20f5abb5a0dbc0618cfd967fe117a4fe8a4746f5` passed all five source-validation jobs in run `52258381798`, including `postgres-migration-test`; browser-worker run `52258381794` also passed. The SQL log confirms the isolated test created the NOLOGIN/NOSUPERUSER/NOBYPASSRLS issuer role, denied service-role issuance even after deliberately granting broad table privileges, allowed the dedicated issuer to append one fixture, rejected update/delete, and rolled the entire fixture back. This proves the PostgreSQL contract in CI only; it is not a production issuer or migration.
- PR #158 is now correctly stacked on #157 with zero base divergence and only two changed files (`site-validation.yml` and `provider_attestor_role_boundary_test.sql`). It remains draft/open. Vercel checks on the head remain failed due to the account Hobby build-rate limit; no paid upgrade was attempted.
- Read-only production role catalog query returned: `postgres` is non-superuser with CREATEROLE/CREATEDB/LOGIN/BYPASSRLS; `supabase_admin` is superuser; `service_role` is NOLOGIN/NOCREATEROLE/BYPASSRLS; `authenticator` is LOGIN and is a member of `anon`, `authenticated`, and `service_role`. Membership inspection found no provider-attestor role and no service_role membership in such a role. This supports that a dedicated role can be created by the database owner but does not prove a safe, isolated issuer credential/runtime. Do not grant shared `service_role` or broad client/API roles membership in the attestor role. No role or credential was created in production.
- The role catalog and credential-custody caveat were posted on PR #157 (comment `8144543378`). PR #157 remains a documentation-only trust-boundary proposal stacked on #148; #158 is its isolated test follow-on.
- PR #148 current head `cded35d67d6b0aa4a3a70a1e9781a35e9a0015e7` remains exact-head green: source-validation run `52256442186` passed all five jobs and browser-worker run `52256442084` passed. The privileged-evidence provenance gap remains unresolved pending actual issuer implementation and independent review.
- No PR merged, no production role/credential/migration/function/deployment/queue change, no source activation, no live submission, email, payment, paid upgrade or FuelLinkAI work occurred. Release remains **NOT READY**.


## Provider authorization CI corrections — 28 December 2026 (09:50 UTC)
- PR #148's latest reviewed migration guard now blocks protected provider-route/adapter evidence writes from `anon`, `authenticated`, and `service_role`; the SQL fixture deliberately grants broad service-role table writes and verifies they are rejected. This supersedes the earlier finding that service_role writes were permitted.
- PR #148 exact head `37505b4b1360128240decf36b8c2eb5e08451e9f` has a current source-validation run `52259357628` and browser-worker run `52259357505`. Source validation has passed so far; migration and OAuth/Vault jobs were still running at the snapshot. Previous PostgreSQL failures were traced to test-only inconsistencies, not guard failures: (1) a no-op false-to-false route assertion after migration invalidation; (2) synthetic provider fixtures incorrectly inserted while the JWT role was service_role, which the guard correctly rejected; (3) a contradictory assertion expected an owner-approved but unverified submission to be running rather than queued. The fixes are committed in the latest head; the current PostgreSQL result is not yet known and must be checked before calling #148 green.
- PR #158 exact head `20f5abb5a0dbc0618cfd967fe117a4fe8a4746f5` passed all five source-validation jobs in run `52258381798` and browser-worker run `52258381794`; its disposable role test proves the dedicated issuer contract. It remains a draft test follow-on, not production implementation.
- Production role catalog is unchanged from the read-only inspection: `postgres` has CREATEROLE but is not superuser; `service_role` is NOLOGIN/NOCREATEROLE/BYPASSRLS; `authenticator` is LOGIN and member of anon/authenticated/service_role. No provider-attestor role or credential was created.
- The provider-specific trusted issuer remains unimplemented. No PR merged; no production role, credential, migration, function, deployment, queue, source, submission, email, payment or paid-plan change occurred. Release remains **NOT READY**.


## Fail-closed provider-attestor implementation follow-up — 28 December 2026 (08:50 UTC)

- PR #148 now has a fail-closed database identity check in `private.guard_application_provider_attestations()`: only `current_user = 'velora_provider_attestor'` may update provider-attestation columns. Every other principal, including unrelated custom roles, `service_role`, authenticated owners and anonymous callers, is denied protected changes. The designated issuer cannot insert application records, and the trigger compares the full row after removing the attestation-column allowlist so even an accidentally broadened grant cannot mutate applicant content.
- The migration deliberately does not create the issuer role, add memberships, grant production privileges, or provision credentials. The test fixture creates a disposable NOLOGIN/NOSUPERUSER/NOBYPASSRLS role and grants only required test privileges; a deliberately broadened `role_title` grant proves the trigger still blocks non-attestation changes. A second unrelated custom role is explicitly denied by the actual migration trigger. Existing owner and service-role negative tests remain.
- Migration cleanup was moved before trigger installation. The first CI attempt exposed that the migration's own one-time legacy-evidence reset ran after the new deny-by-default trigger and was correctly blocked; the trigger is now installed after that cleanup rather than weakening the issuer allowlist for migration-owner exceptions.
- CI on prior intermediate head `e6a465b9db05a871b226eda6be7daf5f82be8d3a` exposed two test issues: the Node contract assertion was over-escaped, and the PostgreSQL fixture exposed the cleanup/trigger ordering issue. Both were corrected in subsequent commits. Current PR #148 head is `8099261dec0f854873c0a80125052f7735add64b`; source-validation run `52260008860` and browser-worker run `52260008921` were queued at this snapshot. Do not report the revised head as passing until exact-head CI completes.
- PR #153 has advanced to `796c0a38a4e7f8614bba8964ddc975c320510358`; its source-validation run `52259722281` completed successfully. PRs #154, #155, #146, #149 and #150 retain their previously recorded exact-head successes; none is merged or deployed. PR #158's isolated fixture remains separate from the actual #148 migration test.
- The provider-attestation design documents #157/#159 remain design-only and do not provision an issuer. The production issuer credential, provider-specific evidence intake, independently sourced permission records, revocation ledger, staging credential custody and independent security review remain outstanding.
- No PR merged; no production role or credential created; no production migration, Edge Function, deployment, queue, scheduler, source activation, external outreach, payment, live application or paid upgrade occurred. Production remains **NOT READY**.

- Role-provisioning clarification: the proposed #148 migration creates `velora_provider_attestor` as `NOLOGIN NOSUPERUSER NOBYPASSRLS` and grants narrow column-level privileges plus RLS policies. It does not create a login, password/secret, membership, runtime, or production credential. No production migration has been applied. A separate issuer login/runtime and credential custody still require controlled staging setup and independent review.


## PR #148 integration-test follow-up — 28 December 2026 (08:53 UTC)

- The fail-closed provider guard is now at exact head `6cad00c6c234848330551596e48b0c45a2557d90`. The latest PostgreSQL CI run on the prior head `e7adb858a62ac59ed4e9b09489abd46e3db379d7` exposed a real integration-fixture permission issue: the dedicated issuer's UPDATE invoked the existing personal-application ownership trigger, which calls `auth.role()` (and may call `auth.uid()`) as the invoking role. The fixture reported `permission denied for schema auth`.
- The migration now grants the dedicated NOLOGIN issuer only the required `USAGE` on `auth` and EXECUTE on `auth.role()` / `auth.uid()`, in addition to its narrow public-table column grants and RLS policies. This lets the existing ownership trigger evaluate the actor without giving the issuer broad Auth-table access.
- The Node contract assertion failures were corrected: an obsolete guard-message assertion was updated to the current explicit-issuer error, and the SQL column-grant assertion regex was fixed. Exact-head source validation on `67ef69eeed1b97ee437706af9caaff03dc0871c0` passed; the subsequent PostgreSQL run on `e7adb858a62ac59ed4e9b09489abd46e3db379d7` failed only at the Auth-schema permission issue identified above.
- Current exact head `6cad00c6c234848330551596e48b0c45a2557d90` has new source-validation and browser-worker runs queued at this snapshot (`52260689468`, `52260689482`). Do not mark the migration integration as passing until the new PostgreSQL job completes successfully.
- PR #148 remains open/unmerged. No production migration, credential, issuer login, or deployment has been applied. Production remains **NOT READY**.


## Attestor RLS and verifier-login implementation follow-up — 28 December 2026 (09:10 UTC)
- PR #148 now provisions two database roles in its draft migration: `velora_provider_attestor` and `velora_provider_attestor_login`, both initially NOLOGIN/NOSUPERUSER/NOCREATEROLE/NOCREATEDB/NOBYPASSRLS. The login receives SET-only membership (`INHERIT FALSE`) in the attestor role; service_role and authenticator are not members. No password or LOGIN capability is provisioned. An external isolated verifier would need out-of-band credential provisioning and an explicit `SET ROLE` before it could write.
- The migration now adds dedicated SELECT/UPDATE RLS policies for the two application tables, scoped to rows with non-null organization/creator and reviewable status. It grants only route/provider metadata SELECT and attestation-column UPDATE; no CV body, tailored content, or personal document access is granted. The existing trigger restricts attestor changes to provider attestation columns and rejects all other principals' attestation writes.
- The PostgreSQL harness now enables RLS and mirrors owner policies. The attestor can successfully update route/provider fields on both application tables. However, the latest exact head `bb638e78c83598129d3a0169d34070fba677d10c` still fails `postgres-migration-test` in run `52261920114`; browser-worker run `52261920137` passed. The submission-case title-mutation test reaches the trigger and is rejected, but the job-application role-title mutation test does not reach the trigger after the first attestation update (likely because the row no longer matches the status-based RLS predicate). The test should exercise that mutation before the attestation update or explicitly assert row visibility/affected-row count. Temporary `RAISE NOTICE` diagnostic output remains in the migration and must be removed before approval.
- A comment was posted on PR #148 documenting the test-order/RLS issue and removal of temporary diagnostics. The PR remains draft. The design and isolated role test PRs #157, #158 and #159 were closed after their content was consolidated into #148.
- The production role catalog and RLS policies were read-only inspected: both application tables have RLS enabled; existing policies are for authenticated owners/members only. No production role, credential, policy, migration, deployment, queue, source, submission, email or payment change was performed. Production remains **NOT READY** because CI is failing and no provider-specific official-evidence verifier/issuer or isolated runtime has been deployed.


## Provider-attestor trigger follow-up — 28 December 2026

- The #148 PostgreSQL integration run on intermediate head `bb638e78c83598129d3a0169d34070fba677d10c` failed because a trigger expression referenced `NEW.application_type` while firing on `job_applications`; PostgreSQL resolves record fields before evaluating the table-name condition. This was a real trigger defect, not a test-only issue.
- The current #148 migration at `889fa9f58a257377758937e6d8f8a7e0bf23a093` replaces table-specific field references and diagnostic NOTICE output with a generic full-row JSONB comparison after removing only the five allowlisted attestation keys. This protects all remaining columns, including future columns, without referencing fields absent from either trigger table.
- Exact-head workflows have now started: source validation run `52265852595` is queued and browser-worker validation run `52265852621` is in progress. No result is yet available for the current head; do not treat this correction as verified until PostgreSQL integration and all required jobs pass on the same SHA.
- PR #148 remains draft/open/unmerged. No production migration, verifier credential, issuer runtime, deployment or live submission has been performed. Provider-specific independent evidence intake, source-of-permission proof, append-only revocation/audit, staging credential custody and independent security review remain outstanding. Production remains **NOT READY**.


## Provider-attestor test fixture correction — 28 December 2026

- The PostgreSQL integration test on #148 head `889fa9f58a257377758937e6d8f8a7e0bf23a093` failed at the applicant-content mutation assertion because the test UPDATE used a mismatched UUID (`...-3333-...`) rather than the fixture's actual application UUID (`...-8333-...`). The statement affected zero rows, causing the test's explicit FAIL exception; this result did not demonstrate that the issuer bypassed the trigger.
- Corrected the fixture ID in commit `9479471762a5fa595914198c9f267a28680b51d3`. Also updated the Node source-contract test to assert the generic full-row JSONB comparison after removing only the attestation allowlist.
- Exact-head workflows for `9479471762a5fa595914198c9f267a28680b51d3` are queued: source validation `52266069273` and browser-worker validation `52266069264`. The PostgreSQL test has not yet passed on this exact head; keep the result pending until all jobs complete.
- The earlier intermediate trigger field-reference error on `bb638e78...` was addressed separately by the table-agnostic comparison. No production migration or credential was applied; PR #148 remains draft/open. Production remains **NOT READY**.



## Latest attestor test-fixture correction — 28 December 2026 (09:31 UTC)

- PR #148 current head is `9abd1e7bc44d50f7194370ec806d8a3f26b4c28c`. The previous head `a5f94f54c6e73152f343ca97ab01fb7ddd926f73` passed source validation and the other completed checks but failed PostgreSQL at the unrelated-custom-role negative test. The failure was another RLS fixture false-negative: the test role had column grants but no SELECT/UPDATE RLS policy, so the UPDATE could affect zero rows and the test raised its own failure instead of reaching the guard.
- Commit `9abd1e7bc44d50f7194370ec806d8a3f26b4c28c` adds test-only SELECT and UPDATE policies for the unrelated custom role, dropped immediately after the negative test. The production migration and production RLS policies are unchanged. This makes the test exercise the actual fail-closed trigger with a visible row. PR comment `8145825132` records the diagnosis and asks for exact-head verification.
- Exact-head workflow run `52266692220` is queued/in progress; the PostgreSQL migration test has not yet completed. Do not mark #148 green until all five jobs pass on this SHA. The dedicated issuer still has no independent provider-specific evidence intake, isolated credential/runtime, revocation ledger or independent security approval.
- PR #145 ledger head `4c2553279357110de1115ffd4c11b04e642ded03` completed all five jobs successfully in run `52266117335`. This appended ledger update creates a new head and must receive its own exact-head CI.
- PR #156 remains a separate, divergent source-reservation candidate: compared with #149 it is 8 commits ahead and 16 behind from merge base `239b89a2f6ccc65093b0585fb34f5c69a017d4d8`. Do not merge both implementations or treat them as interchangeable without reconciliation.
- No PR merged; no production migration, role/credential creation, function deployment, cron/queue mutation, source activation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY**.


## Exact-head CI refresh — 28 December 2026 (provider-route denial regression)

- PR #148 current head is `1c9ad828ae7b19c4078e3ebdf8422a938b16f26b`. Browser-worker validation run `52267479968` passed. Source-validation run `52267479985` failed in PostgreSQL step `Test provider-bound application claims and atomic owner approval`.
- The failing assertion is the authenticated application owner's attempt to set `job_applications.submission_route_verified=true`. The update affected one row instead of raising `insufficient_privilege`. The preceding owner-authored adapter-permission JSON mutation was rejected, but the route-flag mutation was not. This is a real unresolved authorization-test failure; do not waive or weaken it.
- PR comment `8146278197` records the exact-head failure and requires diagnosis of trigger execution/identity plus a regression proving the route flag cannot be self-verified. The PR remains open and unmerged.
- PR #145 ledger head `7ffe242a50623a627532110a1aad9cc1be357496` completed all five source-validation jobs successfully in run `52266759726`. This confirms the documentation change only; it does not imply production readiness.
- No production migration, issuer credential/runtime provisioning, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY**.


## Exact-head CI refresh — 28 December 2026 (post-approval claim regression)

- PR #148 current head is `13e5962521419fd16e983a3917dc91f01b2c9e5f`. Browser-worker validation run `52269853634` passed. Source-validation run `52269853739` passed source validation and all three Shopify migration/Vault/OAuth checks, but failed the PostgreSQL provider-authorization integration test.
- The current failure differs from the prior owner route-flag assertion. After the isolated dedicated-attestor fixture, the test clears the synthetic route/adapter evidence, approves a generic submission task, and then `velora_claim_submission_tasks()` returns a task despite the expected missing trusted provider provenance. The claim RPC contains provider-evidence predicates; exact row state and returned task refs immediately before/after the claim need diagnostic capture.
- PR comment `8146398945` records the finding and requests diagnostics without weakening claim predicates or changing the expected zero-claim assertion. PR #148 remains open/unmerged; production provider attestation remains unprovisioned.
- PR #145 ledger head `b2eafd69e716a30613737cc7a0a03fdbb1ca10bc` passed all five source-validation jobs in run `52269604657`.
- No production migration, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY**.


## Provider claim diagnostic commit — 28 December 2026

- PR #148 diagnostic test commit `b4f798a88bb3d741126d7c53cf437024b5def9ae` preserves the expected zero-claim assertion and captures the complete submission-case row plus relevant submission-task fields before and after the post-approval claim. The structured failure detail is intended to identify which eligibility predicates remain true or which case/task the RPC actually claims.
- PR comment `8146408577` records the diagnostic-only change. No claim predicate, production migration, issuer behavior or expected security outcome was weakened. Exact-head CI has not yet been observed for this commit; pending verification.
- Previous PR #148 head `13e5962521419fd16e983a3917dc91f01b2c9e5f` had a passing browser-worker run `52269853634` and failed PostgreSQL source-validation run `52269853739` at the post-approval missing-provenance assertion.
- PR #145 ledger commit `b2eafd69e716a30613737cc7a0a03fdbb1ca10bc` passed all five source-validation jobs in run `52269604657`.
- No production migration, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY**.


## Provider-attestor cleanup and test delimiter correction — 28 December 2026

- PR #148 head before the latest correction was `c369d63ad60a36bf7394d7fbfd926338b1e45038`. Browser-worker run `52270535679` passed. Source-validation run `52270535661` passed source validation; Shopify jobs were still in progress at the last refresh; PostgreSQL failed in the SQL test harness at line 466 with syntax error near `$`.
- The preceding failure from run `52270421446` is now understood: the test attempted to clear synthetic provider attestations as the migration-owner identity after the guard trigger had been installed. The trigger correctly denied it. The current test uses `SET ROLE velora_provider_attestor` for this synthetic cleanup; the CI output confirmed both application and submission-case cleanup updates succeeded. This does not provision or authorize any production issuer.
- A separate malformed anonymous block delimiter (`DO $` instead of `DO $$`) was fixed in test-only commit `394c77c7f777199a70a8f5130c9acf60fbfa33dc`. PR comment `8146449741` records the diagnosis. Exact-head CI for this commit is pending.
- PR #145 ledger head `e2a396b24322fc87297a4b9ac4d1dd2ce6d4cc07` passed all five source-validation jobs in run `52270449854`.
- No production migration, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY**.


## Exact verification of SQL delimiter correction — 28 December 2026

- PR #148 run `52270680452` on the prior test commit failed at the anonymous block because the file still contained `DO $`, not `DO $$`. The earlier attempted replacement commit `394c77c7f777199a70a8f5130c9acf60fbfa33dc` had not actually persisted the second dollar character; the PostgreSQL log caught this. Do not mark that attempt as a successful fix.
- The replacement was then applied with a callback-based literal replacement and verified by fetching the exact resulting commit. PR #148 test-only commit `23fdd6b2a55b2bb97e588462ed9ccf255da6200b`, blob `1bbc87b33f14d333c0d88bbb7a5a3e4314d44161`, contains the exact `DO $$` delimiter. PR comment `8146482814` records the correction. Exact-head CI is pending.
- In run `52270680452`, PR #148 browser-worker run `52270680976` passed; source validation, Shopify migration and Vault runtime passed; PostgreSQL failed only at the malformed delimiter; Shopify OAuth E2E was still in progress at the last refresh. This is not a passing source-validation suite.
- PR #145 ledger head `399bb8fd0d0569e3546e4e879f55b82b4f98248d` source validation had started in run `52270713697`; its exact-head run had not completed at the last refresh.
- No production migration, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY**.


## Provider authorization assertion and secondary fixture repair — 28 December 2026

- PR #148 exact-head run `52270881288` (commit `23fdd6b2a55b2bb97e588462ed9ccf255da6200b`) passed source validation, Shopify migration, Shopify Vault runtime, Shopify OAuth E2E and browser-worker validation, but PostgreSQL integration failed later in the test fixture setup.
- Crucially, PostgreSQL output now confirms the original post-approval security assertion passed: the submission case was cleared to `submission_route_verified=false`, `adapter_verified=false`, null verified URL, generic provider and empty adapter evidence; the owner-approved task remained queued with `submission_allowed=false`; `velora_claim_submission_tasks()` returned zero rows. The test proceeded past that assertion before failing at a subsequent fixture insert.
- The later failure was a secondary test-fixture defect: after installing the guard trigger, test code inserted several already-attested application rows as the database owner. The migration correctly rejected those inserts. Test-only commit `7b9d1005790677620c65334dcac6b409bdfd87b3` now creates neutral/unverified rows first, then issues only attestation-column updates as `velora_provider_attestor`; the attestor cannot insert records or change non-attestation columns. The additional grant submission-case fixture follows the same insert-unverified-then-attest pattern. PR comment `8146567559` records the diagnosis.
- PR #148 exact-head source validation run `52271395494` was queued at the last refresh; no pass is claimed yet.
- PR #145 ledger head `3e73cbcb74136b4c5d7e8d4bc34ccda095c2ee97` passed all five source-validation jobs in run `52270916418`.
- No production migration, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY** pending complete exact-head CI, independent review and provider-attestor runtime controls.


## Exact-head PostgreSQL result and source-rights branch reconciliation — 28 December 2026

- PR #148 head `7b9d1005790677620c65334dcac6b409bdfd87b3`, source run `52271395494`: `validate-source`, `postgres-migration-test`, and `validate-shopify-migration` passed; `validate-shopify-vault-runtime` and `validate-shopify-oauth-e2e` were still in progress at the last refresh. Browser-worker run `52271395564` passed. This is a partial, not complete, workflow result.
- The PostgreSQL integration suite now passes on this exact PR #148 head, including the previously failing post-approval claim assertion and the test-only attestor-issued fixture setup. The migration itself was not weakened.
- The latest ledger head before this entry, `54411462745b56314222c7140a6ed71f88797b74`, was running source validation as run `52271449532`; source validation had passed while PostgreSQL and other jobs were still in progress at the last refresh.
- Fresh commit comparisons reconfirmed source-rights dependency ancestry: #154 is four commits ahead of #149 and zero behind; #155 is three commits ahead of #154 and zero behind. #156 remains divergent from #149 (8 ahead / 16 behind, merge base `239b89a2f6ccc65093b0585fb34f5c69a017d4d8`). Do not merge #156 alongside the #149→#154→#155 chain without explicit reconciliation.
- No production migration, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY** pending full CI, independent security/source-rights review, staged migration/rollback, and a real provider-attestor runtime with evidence controls.



## Exact-head CI completion — 28 December 2026

- PR #148 head `7b9d1005790677620c65334dcac6b409bdfd87b3`: source-validation run `52271395494` completed successfully with all five jobs passing: source/static contract validation, PostgreSQL migration/integration (including isolated provider-attestor identity and immutable-issuance tests), Shopify migration, Shopify Vault runtime and Shopify OAuth E2E. Browser-worker run `52271395564` also passed.
- The provider-attestation migration/test boundary is therefore verified by exact-head CI. It remains only a trust-boundary control and test fixture: no production issuer, credentials, provider-specific evidence intake, expiry/revocation service or independently reviewed recovery/re-issuance process has been provisioned.
- PR #148 is open and unmerged, now marked non-draft, with `velora-security-reviewers` requested. Independent security review remains outstanding. Vercel preview checks/build-rate limits and staging/release validation remain separate gates.
- PR #145 latest head `4375bc32e12e26c0d4d759d3c312d1c15c913c2e`: source-validation run `52271599060` completed successfully with all five jobs passing, including PostgreSQL migration tests, Shopify migration, Vault runtime and OAuth E2E.
- Source-rights dependency ancestry remains #149 → #154 → #155; #156 is divergent and must not be combined without explicit reconciliation. No PR was merged.
- No production migration, deployment, queue mutation, live submission, external email, payment, paid upgrade or FuelLinkAI-Project work occurred. Production remains **NOT READY** pending independent reviews, source-rights/provider evidence controls, staged migration and rollback, deployment and live operational validation.


## Vercel check refresh — 28 December 2026

- On PR #148 head `7b9d1005790677620c65334dcac6b409bdfd87b3`, both Vercel project checks currently report failure with the Hobby build-rate-limit upgrade URL. GitHub Actions source validation and browser-worker validation remain successful; this Vercel failure is an external build-capacity/account-plan blocker, not a passing preview deployment.
- On the latest ledger head before this entry, `b4249f2ba4d2e5a00b3cd576baa5d9c809db15fd`, `velora-intelligence-site` reports success while `velora-intelligence-site-org` reports failure. No claim is made that a preview or production deployment was generated from this ledger commit; no paid upgrade was attempted.
- The ledger commit's new Actions run was not yet visible at the time of this check. Do not claim its CI passed until an exact-head run appears and completes.
- No merge, production migration/deployment, live application submission, external email, payment or paid upgrade occurred. Production remains **NOT READY**.


## Exact-head verification and refreshed release blockers — 28 December 2026

- PR #148 has advanced since the previous ledger entry. Current head is `c0c8db7f181ea1b894b89e00e5368068f0a7c044`. Source-validation run `52272341866` completed successfully with all five jobs passing: source validation, PostgreSQL migration/integration, Shopify migration, Vault runtime and OAuth E2E. Browser-worker run `52272341998` also passed. PostgreSQL explicitly exercised the isolated provider-attestor identity and immutable issuance boundary.
- PR #148 is open, non-draft and unmerged; mergeable is currently reported true. `velora-security-reviewers` is requested, but no review submissions or inline review threads are recorded. This does not constitute independent review or production issuer provisioning.
- PR #148 Vercel status contexts currently both fail with the Hobby build-rate-limit upgrade URL. No successful preview deployment is established and no paid upgrade was attempted.
- PR #145 current head `9a865c2814413abbb7f86e8b32c911d5947c66dc` passed all five source-validation jobs in run `52271998404`, including PostgreSQL, Shopify migration, Vault runtime and OAuth E2E. Its two Vercel status contexts currently fail with the same Hobby build-rate-limit blocker.
- PR #153 exact head `7768a7e726c84a3fa333b9bd9ec7955653003240` passed all five jobs in run `52260682807`, including the Paystack-bound receipt verification tests. This prevents untrusted user-submitted referral evidence from being treated as collected revenue; no live payment or collected revenue is thereby established.
- PR #154 (`6f9178c...`), #155 (`effc152...`) and #156 (`a4895b8...`) retain their previously recorded five-job exact-head CI passes. #149→#154→#155 remains a linear dependency chain; #156 remains a separate current-preflight candidate and must not be merged alongside the original chain.
- No independent security review is recorded for the security/source-rights/payment-sensitive PRs. CI success is not reviewer approval, production schema validation, source-rights approval or deployment evidence.
- No PR was merged; no production migration, Edge Function deployment, source activation, queue mutation, live application submission, external email, payment or paid upgrade occurred. Production remains **NOT READY**.


## Production attestation immutability gap identified — 28 December 2026

- A code review of PR #148 exact head `c0c8db7f181ea1b894b89e00e5368068f0a7c044` found a gap between the isolated role-boundary test and the production migration. The disposable test table proves INSERT-only append-only behavior, but the production migration does not create an equivalent immutable provider-attestation ledger. It grants `velora_provider_attestor` UPDATE access to attestation columns on `job_applications` and `velora_submission_cases`, including the JSON evidence fields.
- The trigger restricts the attestor to those columns, but does not prevent replacement/clearing of previously issued evidence or preserve immutable issuance/revocation history. The current claim predicates read mutable application/case fields.
- Added PR #148 comment `8146783131` requesting an actual production append-only attestation/event ledger, INSERT-only issuer, separate revocation events, exact app/provider/URL/adapter binding, and PostgreSQL tests against the production schema. No guard was weakened and no production credentials were provisioned.
- This is an additional release-blocking security design gap even though exact-head GitHub Actions source validation and browser-worker validation pass. Independent security review remains absent.
- PR #145 previous head `9a865c2814413abbb7f86e8b32c911d5947c66dc` passed all five source-validation jobs in run `52271998404`; the new ledger update requires its own exact-head CI verification.
- No PR was merged; no production migration, deployment, live submission, external email, payment or paid upgrade occurred. Production remains **NOT READY**.


## Live continuation addendum — 28 December 2026, 11:15 WAT

This addendum supersedes conflicting older snapshot statements above where the repository state has since advanced. It is an evidence update, not a production-readiness declaration.

### Current repository and pull-request inventory

- Repository: `velora-intelligence-org/velora-intelligence-site`; audited `main` SHA remains `033a7a1aa02f474b555f5ce4ab7731b62be5668a` in the latest available PR metadata.
- A fresh GitHub search returned **54 open PRs** (not 53 or 45). This is a live search result, not a complete disposition review. The previous ledger's claim that the full 53-PR inventory had been recorded is stale; the 54-PR inventory and per-PR disposition still need reconciliation.
- No PR was merged or closed during this continuation.

### Exact-head CI refresh

| PR / work | Exact commit | Evidence | Current interpretation |
|---|---|---|---|
| #145 completion ledger | `6c265224c1ba7aac6284f45d97ca125f08472248` | Run `52272844501`; all five jobs completed successfully: validate-source, postgres-migration-test, validate-shopify-migration, validate-shopify-oauth-e2e, validate-shopify-vault-runtime | Documentation candidate CI passed. Both Vercel status checks still fail at the account Hobby build-rate limit; no preview is established. |
| #148 provider authorization | `3a2ec74d9307bd21674c386fcc8bdfa236444459` | Source run `52272746347` and browser-worker run `52272746255`, both completed successfully | Exact-head CI passed. PR is open and non-draft, mergeable according to GitHub metadata. Requested team `velora-security-reviewers`; review submission list and inline review-thread list are both empty. Vercel preview remains blocked by Hobby build-rate limit. |
| #153 revenue receipt integrity | `7768a7e726c84a3fa333b9bd9ec7955653003240` | Previously recorded run `52260682807` | All five jobs passed per prior exact-head record; no production revenue is proven and ledger remains zero rows. |

### Provider authorization: corrected and remaining trust-boundary findings

PR #148's current revision corrects the earlier direct-forgery gap: the protected-field trigger rejects `anon`, `authenticated`, and `service_role` writes, including service-role BYPASSRLS attempts. The isolated role-boundary test grants broad service-role table privileges and verifies that forged protected writes fail. This supersedes the earlier statement that ordinary service-role direct writes were still possible.

The production design is **still not complete**:

- The current migration grants the dedicated NOLOGIN attestor scoped column UPDATE access to the attestation fields on `job_applications` and `velora_submission_cases`; it does not add a production append-only attestation/event ledger.
- The append-only issuance proof is performed on a separate isolated test table, not on the production application/case schema. Therefore it does not prove immutable production issuance, revocation history, or resistance to replacing/clearing previously issued evidence.
- The migration's claim predicates continue to consume mutable JSON evidence on the application/case rows. A distinct issuer runtime, official provider evidence retrieval/validation, isolated credential custody, staging provisioning, exact attestation identity, immutable issuance and separate revocation event are not implemented.
- The new `docs/PROVIDER_ATTESTATION_TRUST_BOUNDARY.md` accurately records this as a design proposal and release blocker. Do not describe the append-only production ledger as implemented.
- Keep the queue fail-closed. Do not provision production credentials, grant shared service-role membership in the attestor role, weaken the trigger, or enable application claims. Independent security review remains absent.

### Release posture

Production remains **NOT READY**. No production migration, Edge Function deployment, queue activation/requeue, live application submission, external outreach, payment mutation, email activation, Vercel promotion, paid upgrade, or merge was performed. The Hobby build-rate limit is an external account-plan blocker; it is not a reason to bypass review or purchase an upgrade.

### Immediate safe follow-through

1. Treat #148's exact-head CI as passed, but keep it blocked on the production append-only attestation design, real provider issuer/credential isolation, staging validation, and independent security review.
2. Reconcile the 54 open PRs into one dependency-aware inventory; do not merge overlapping reservation chains (#149/#154/#155 versus #156) together.
3. Continue per-PR exact-head CI, source-rights and migration provenance review without applying changes to production.


## Follow-up exact-head refresh — 28 December 2026, 11:25 WAT

- PR #148 advanced after the previous ledger commit to `9e175dcc566f9bf4d09841598b41fd339d54b1df`. Exact-head source validation run `52273995649` and browser-worker run `52273995745` both completed successfully. Both Vercel status contexts still fail at the Hobby build-rate limit.
- PR #148 remains open, unmerged and non-draft; GitHub reports mergeable=true. The `velora-security-reviewers` team remains requested, but the review list and inline review-thread list are empty.
- Current PR description and `docs/PROVIDER_ATTESTATION_TRUST_BOUNDARY.md` explicitly retain the remaining release blockers: no independent provider-specific issuer/runtime, no isolated credential custody, no staging re-issuance path, and no production append-only issuance/revocation ledger. The disposable role-boundary test is not production schema proof. The migration still grants scoped UPDATE on the protected attestation columns to the dedicated attestor role; claim predicates still evaluate mutable JSON fields.
- The latest commit on PR #145's ledger branch is `46715e76f71f680ee4570699e069fed1b89996af`; GitHub PR metadata reports mergeable=false. No workflow run was present for that exact docs-only commit when checked. Both Vercel contexts fail at the Hobby build-rate limit. No merge attempted.
- No production action, credential provisioning, deployment, queue mutation, live submission, external outreach, payment change, paid upgrade, or merge was performed.

**Disposition:** #148 exact-head CI is green but production authorization remains fail-closed and not releasable. Independent review and a production-equivalent append-only attestation/issuer design are still mandatory.


## Source-rights dependency and revenue CI refresh — 28 December 2026, 11:35 WAT

### Source-rights and reservation branch ancestry

The following PR heads and compare results were refreshed:

- #119 head `fc2fb4c7b31c89ac1c7475ccbd3f3348c28a62b7`: source validation run `52168466803`, action-approval/audit run `52168466754`, and public-schema permission run `52168466761` all passed. The head remains 93 commits ahead of main by prior comparison; Vercel checks fail at the Hobby build-rate limit.
- #149 head `53e8d9bbea4e8556c7fedfa642309a4a748f118d`: source validation `52236463939` passed; both Vercel preview contexts currently report success. This does not authorize merge or production migration.
- #154 head `6f9178cef0d7a9ac215eae4b2b500ba1f9a289f9`: source validation `52239880344` passed. Compare #149 → #154 remains exactly 4 commits ahead / 0 behind.
- #155 head `effc152d15f50b5204e049690887061226156726`: source validation `52240262599` passed. Compare #154 → #155 remains exactly 3 commits ahead / 0 behind. This adds a read-only Grants.gov identity/status evaluator and deterministic tests; it is not wired to production discovery or status persistence.
- #156 head `a4895b89124d371dbe4e4aea574bfa8f1826f7bb`: source validation `52255129665` passed, but compare #149 → #156 remains diverged: 8 commits ahead / 16 behind, merge base `239b89a2f6ccc65093b0585fb34f5c69a017d4d8`. Do not merge both reservation implementations or assume #156 supersedes the #149 → #154 → #155 chain.
- GitHub metadata currently reports #119, #149, #154, #155 and #156 open and mergeable. #155 and #156 are drafts. No branch in this chain was merged or deployed to production.

### Revenue receipt integrity

- PR #153 advanced from its earlier recorded head to `c5d0939c62825e123173073ccda25b891fc7ffb4`.
- Exact-head source validation run `52274093466` passed.
- Both Vercel preview contexts fail at the Hobby build-rate limit.
- This is code/test evidence only. The global revenue ledger remains zero rows in the last production read-only audit; no paid revenue or settlement is established.

### Ledger commit status

This addendum is part of the documentation-only ledger branch. Its new commit must receive exact-head CI and status verification; do not infer validation from earlier commits. Vercel build-rate limits remain external plan constraints. Production remains **NOT READY**.



## Exact-head CI and security review refresh — 28 December 2026, 18:00 WAT

- PR #145 ledger branch head `1848c90d13065cb3722f4396c02ab51173451994` completed exact-head GitHub Actions source validation successfully in run `52274476009`. This workflow reported one source-validation run; it does not establish a successful Vercel preview. Both Vercel project status contexts remain failed with the Hobby build-rate-limit upgrade URL. No paid upgrade or deployment was attempted.
- PR #148 remains open, unmerged and non-draft at head `9e175dcc566f9bf4d09841598b41fd339d54b1df`. Exact-head source validation `52273995649` and browser-worker validation `52273995745` both passed. Review submissions and inline review threads are still empty despite the requested `velora-security-reviewers` team. Its production append-only attestation ledger, independently verifiable issuer/runtime, isolated credential custody and staging re-issuance path remain unimplemented release blockers. Do not merge or enable claims.
- PR #153 remains open and unmerged at head `c5d0939c62825e123173073ccda25b891fc7ffb4`; exact-head source validation run `52274093466` passed. Both Vercel preview status contexts remain failed due to the Hobby build-rate limit. This does not establish payment settlement or revenue; the latest production ledger audit still showed zero rows.
- The latest open-PR search returned 54 matching open PRs, but the search result is not a completed per-file disposition review. The full inventory and stacked branch dependencies remain outstanding.
- No PR was merged; no production migration, Edge Function deployment, scheduler/queue mutation, live application submission, external outreach, payment mutation, email activation, Vercel promotion or paid upgrade was performed. Production remains **NOT READY**.



## Completion-ledger exact-head CI confirmation — 28 December 2026, 18:05 WAT

- The ledger commit `b17c913cc463124f841566988841446e86ead360` completed exact-head GitHub Actions run `52274979822`. All five jobs passed: `validate-source`, `validate-shopify-vault-runtime`, `postgres-migration-test`, `validate-shopify-oauth-e2e`, and `validate-shopify-migration`.
- Both Vercel project status contexts remain failed with the Hobby build-rate-limit URL. GitHub Actions success is not a successful Vercel preview or deployment.
- PR #145 remains open and unmerged. GitHub now reports mergeable=true; this metadata does not waive required review, deployment, or production-release gates.
- PR #148 remains open at exact head `9e175dcc566f9bf4d09841598b41fd339d54b1df`; source and browser-worker runs `52273995649` and `52273995745` passed. A fresh review check returned zero submitted reviews and zero inline review threads; `velora-security-reviewers` remains requested. Production append-only provider-attestation issuance/revocation, trusted issuer runtime, credential custody, staging recovery and independent review remain release blockers.
- PR #153 remains open at exact head `c5d0939c62825e123173073ccda25b891fc7ffb4`; source validation run `52274093466` passed. The prior production revenue ledger audit showed zero rows; no settlement or revenue is claimed.
- No PR was merged; no production migration, Edge Function deployment, scheduler/queue mutation, live application submission, outreach, payment mutation, email activation, Vercel promotion, paid upgrade or FuelLinkAI-Project work was performed. Production remains **NOT READY**.



## Source-rights branch reconciliation and CI progress — 28 December 2026, 18:12 WAT

- The current linear source-rights implementation chain is confirmed by GitHub compare: PR #149 branch `fix/atomic-source-ingestion-reservations` is the base of PR #154 branch `fix/source-rights-field-scope-alignment-rebased` (4 commits ahead, 0 behind); PR #155 branch `prototype/grantsgov-readonly-status-match-rebased` is based on #154 (3 commits ahead, 0 behind). Preserve this review order and do not collapse the chain without reviewing the full combined migration/importer diff.
- PR #156 branch `fix/atomic-source-ingestion-reservations-current-preflight` is an alternative reservation implementation on the older #119 preflight branch. Compared with #149 it is diverged (8 commits ahead, 16 behind; merge base `239b89a2f6ccc65093b0585fb34f5c69a017d4d8`) and repeats the same reservation migration and helper/test surfaces. It must not be merged alongside #149 or treated as a clean superseding rebase. Keep #156 as an alternative review candidate until its implementation is reconciled against the #149 → #154 → #155 chain.
- Ledger commit `8b9e99494e6d46429825a3024fd5736aceb298d9` run `52275184820` is still in progress at this snapshot: `validate-source`, `validate-shopify-migration`, `validate-shopify-vault-runtime`, and `postgres-migration-test` passed; `validate-shopify-oauth-e2e` remains in progress. This is partial CI, not a completed exact-head pass.
- Both Vercel status contexts remain failed due to the Hobby build-rate limit. No preview/deployment is claimed. No PR was merged and no production source registry, migration, importer, queue, scheduler, payment, email, application or deployment state was changed.



## Completed ledger CI confirmation — 28 December 2026, 18:15 WAT

- Exact-head workflow `52275184820` for ledger commit `8b9e99494e6d46429825a3024fd5736aceb298d9` has now completed successfully. All five jobs passed: source validation, Shopify migration, Shopify Vault runtime, Shopify OAuth E2E, and PostgreSQL migration tests.
- The subsequent documentation commit `d856756dd82bdef40dc963bea3987afa2764e2f5` records the source-reservation branch reconciliation; no exact-head workflow run was visible for that newer commit at the time of this check.
- The two Vercel project status contexts remain failed with the Hobby build-rate-limit URL. GitHub Actions passing does not establish a successful Vercel preview or deployment.
- No merge, production migration, deployment, live application submission, external outreach, payment mutation, email activation, scheduler/queue activation, paid upgrade or FuelLinkAI-Project action occurred. Production remains **NOT READY**.



## Latest completion-ledger verification — 28 December 2026, 18:18 WAT

- The current ledger PR head `4ae6e63b8b199af1d3eed04231220e2cd6409b12` has exact-head workflow `52275392608` completed successfully. All five jobs passed: source validation, Shopify OAuth E2E, Shopify migration, Shopify Vault runtime, and PostgreSQL migration tests.
- Both Vercel status contexts remain failed with the Hobby build-rate-limit destination. No successful Vercel preview or production deployment is established by these results.
- PR #148 remains open at `9e175dcc566f9bf4d09841598b41fd339d54b1df`; current review queries return zero submitted reviews and zero inline review threads. The production append-only provider-attestation/event model and independent issuer remain absent. No merge or credential provisioning.
- A fresh repository-scoped search returns 54 open pull requests. This is an inventory count, not a claim that every PR has received an individual code/security disposition; the source-reservation dependency analysis above is a focused reconciliation of the current critical chain.
- No production mutation, merge, deployment, live submission/outreach, payment/email activation, paid upgrade or work on FuelLinkAI-Project occurred. Production remains **NOT READY**.


## Verification refresh — 28 December 2026 (latest connector snapshot)

- Ledger PR #145 head `737f972678daaa856f5d14161ea7aa7bc25ab349` completed exact-head GitHub Actions run `52275716440`. All five jobs passed: `validate-source`, `postgres-migration-test`, `validate-shopify-migration`, `validate-shopify-vault-runtime`, and `validate-shopify-oauth-e2e`.
- The same commit still reports both Vercel project status contexts as failed, with the build-rate-limit upgrade destination. This is not a successful preview or deployment. No paid plan change was attempted.
- PR #148 remains open and unmerged at `9e175dcc566f9bf4d09841598b41fd339d54b1df`. Its exact-head source validation run `52273995649` and browser-worker validation run `52273995745` both completed successfully. The latest review queries still return zero submitted reviews and zero inline review threads; `velora-security-reviewers` remains requested. The production append-only attestation/revocation ledger, independently verifiable issuer runtime, credential custody, and staging recovery path remain absent. Do not merge or enable provider-gated claims.
- PR #153 current head is `322ab8f01b3984b5e5a5e346a62972d533418fdb`. Exact-head workflow `52275737288` has four jobs completed successfully while `postgres-migration-test` remains in progress at this snapshot. No all-jobs pass is claimed. Its production rollout remains gated; the last read-only revenue ledger audit showed zero rows and no paid settlement is established.
- A fresh repository-scoped search returned 54 open PRs. This remains an inventory count, not a completed per-PR security disposition.
- No PR was merged; no production migration, Edge Function deployment, scheduler/queue mutation, live application submission, external outreach, payment mutation, email activation, Vercel promotion, paid upgrade, or FuelLinkAI-Project action was performed. Production remains **NOT READY**.


## Revenue exact-head completion — 28 December 2026

- PR #153 head `322ab8f01b3984b5e5a5e346a62972d533418fdb` workflow `52275737288` subsequently completed successfully with all five jobs passed: source validation, PostgreSQL migration tests, Shopify migration, Shopify Vault runtime, and Shopify OAuth E2E.
- This does not establish a live Paystack settlement or collected revenue. The last production revenue-ledger read-only audit returned zero rows. No migration, function deployment, payment request, order mutation, or revenue write was performed.


## Follow-up CI and source-reservation reconciliation — 28 December 2026

- Ledger commit `cebd958dada44e8a2e07133e3f8b7387c61f8438` completed workflow `52275961990` successfully. All five jobs passed: source validation, PostgreSQL migration tests, Shopify migration validation, Shopify Vault runtime validation, and Shopify OAuth E2E. PR #145 remains open and unmerged; this is CI evidence, not a deployment.
- PR #149 and draft PR #156 both contain the exact same atomic reservation migration blob `fc46f56e11cbc3b552d6dcbe39eb8473c3936566` at `supabase/migrations/20261227234500_atomic_source_ingestion_reservations.sql`. They are not equivalent branch histories: comparing PR #149 head `53e8d9bbea4e8556c7fedfa642309a4a748f118d` to PR #156 head `a4895b89124d371dbe4e4aea574bfa8f1826f7bb` reports diverged histories (8 commits ahead, 16 behind; merge base `239b89a2f6ccc65093b0585fb34f5c69a017d4d8`), with additional CI/preflight and concurrency-test changes on #156. Do not merge both branches or replay the migration twice. Keep #149 as the existing non-draft migration candidate and #156 as a review-only alternative until an independent review chooses one consolidated path.
- PR #154 remains stacked directly on #149, and PR #155 remains stacked directly on #154. Their dependency order must be preserved during any future review/rebase; no merge or migration application is authorized by this ledger entry.
- PR #148 remains open and unmerged; its protected application fields still rely on mutable evidence JSON rather than a production append-only attestation/revocation ledger. The independent security review and trusted issuer/evidence controls remain outstanding.
- The open-PR inventory remains 54. This is not a complete per-PR disposition.
- No production schema, scheduler, deployment, provider credential, email, application, payment, or paid-plan state was changed.


## Evening production-readiness refresh — 28 December 2026, approximately 20:25 WAT

- PR #148 current head is `9cf5ec26496fd57032c3c78f7503cbf84760dff5`. Exact-head workflow `52367566034` completed with all five jobs passed, including PostgreSQL migration tests; browser-worker workflow `52367566203` also passed. The earlier failure on run `52281577574` belongs to an earlier head and is superseded. PR remains open/unmerged; submitted independent reviews and inline review threads remain zero. Candidate branch CI is not production authorization or proof of a provisioned provider issuer.
- PR #153 current head remains `741eeb1874aa2a7ac341848c5474cb74fe4b8216`; exact-head source-validation workflow `52280993530` passed all five jobs. The generic service-role trust-boundary concern remains unresolved. Read-only production catalog evidence: `public.store_orders` has no user-defined trigger; the only listed RLS policy is authenticated owner SELECT; `service_role` has INSERT, SELECT and UPDATE privileges. The candidate receipt trigger accepts caller-authored JSON evidence and checks an existing paid order, but does not itself prove which service-role function created that paid order. Until a dedicated, independently authenticated Paystack verifier boundary protects both the paid-order transition and receipt verification, this PR must not be treated as establishing trusted cash receipts. No live Paystack payment or revenue write was performed.
- Supabase Edge Function inventory refreshed: 72/72 functions report ACTIVE; 40 have `verify_jwt=true`, 32 have `verify_jwt=false`. The 32 JWT-disabled endpoints require endpoint-specific authentication review; static marker checks are not a penetration test. Two deployed slugs `velora-agent-` and `paystack-verify-` remain without corresponding source files on `main`. A full 72-function deployed-source parity comparison was not completed; only the earlier eight-function spot comparison is established.
- A fresh 24-hour `cron.job_run_details` aggregate returned 3,489 runs: 2,593 succeeded across 22 jobs, 896 failed across 21 jobs. Of the failures, 889 are explicitly `job startup timeout`; the remaining seven are statement-timeout failures. Startup timeouts are clustered through approximately 16:56 UTC on 28 December; subsequent successes were observed, including a latest success at 19:25 UTC. The largest timeout groups include `velora-uk-procurement-process-2m` (177), `velora-global-work-application-queue-5m` (92), `velora-requeue-verified-application-preparation-5m` (72), `velora-reconcile-stale-email-sends-5m` (72), `velora-grantsgov-detail-enrichment-5m` (64), and `velora-route-finder-6m` (58). This confirms an operational reliability incident; the later success does not establish root-cause resolution. No cron schedule, timeout, worker or queue was changed.
- Repository-scoped open PR inventory remains 54. Critical PRs #119, #146, #148, #149, #150, #153, #154, #155 and #156 remain open. PR #149/#154/#155 stack and #156 is the divergent duplicate-migration alternative described above. No independent reviews were returned for the checked critical PRs; team review requests remain requests only.
- No merge, production migration, Edge Function deployment, scheduler mutation, Vercel promotion, live email/outreach, live application submission, payment mutation, paid upgrade or FuelLinkAI-Project action occurred. Production remains **NOT READY**.


## Full deployed Edge Function source-path reconciliation — 28 December 2026

A recursive GitHub `main` tree (`448` entries, not truncated) was compared with the live Supabase Edge Function inventory (`72` deployed functions). This is a path/name existence comparison, not a source-content/hash parity test.

- Deployed functions with an exact matching `supabase/functions/<slug>/index.ts` path: **50**.
- Deployed functions with no matching source path on `main`: **22**.
- Repository function source paths with no corresponding deployed slug: **3** (`commerce-connection-callback`, `velora-business-outreach-enqueue`, `velora-email-reconciliation-review`).
- Of the 22 deployed-but-untracked slugs, **13** have `verify_jwt=false` and **9** have `verify_jwt=true`. This classification is not proof of exploitable access; all 22 require source recovery and endpoint-specific auth review.

Missing deployed source paths and current deployed version:
- `velora-platform-connection` v2 (JWT disabled)
- `velora-canadabuys-csv-connector` v5 (JWT disabled)
- `velora-grantsgov-eligibility-retry` v1 (JWT disabled)
- `velora-agent-` v13 (JWT enabled)
- `velora-grantsgov-status-reconciler` v6 (JWT disabled)
- `commerce-operations` v7 (JWT enabled)
- `velora-nocopo-ocds-import` v7 (JWT enabled)
- `velora-taraba-ocds-import` v7 (JWT enabled)
- `velora-nigeria-open-contracting-discovery` v12 (JWT disabled)
- `velora-uk-procurement-discovery` v2 (JWT disabled)
- `velora-source-shape-inspector` v9 (JWT enabled)
- `velora-shopify-sync` v3 (JWT enabled)
- `velora-route-finder` v2 (JWT disabled)
- `velora-south-africa-etenders-discovery` v2 (JWT disabled)
- `velora-portal-handoff` v4 (JWT enabled)
- `velora-proposal-generator` v4 (JWT disabled)
- `velora-referral-revenue-engine` v2 (JWT disabled)
- `paystack-verify-` v9 (JWT enabled)
- `velora-scheduled-freetender-discovery` v6 (JWT disabled)
- `velora-capture-portal-questions` v3 (JWT enabled)
- `velora-global-source-connector-engine` v5 (JWT disabled)
- `scheduled-opportunity-discovery` v11 (JWT disabled)

This supersedes the earlier spot-check statement that only two deployed slugs lacked source files. The wider check proves 22 path gaps. Do not deactivate or overwrite these live functions based on name/path evidence alone: first recover exact deployed source, inspect schedules/invocations/consumers and secrets, compare hashes and runtime settings, then produce reviewed reproducible replacements. Until reconciled, these are unmanaged production drift and a release blocker. No deployed function was modified or disabled.



## Late-evening exact-head refresh — 28 December 2026, approximately 20:33 WAT

- PR #145 current head is `91abbeaf70ffe49b5c10338012e915af6c9b154b`. Exact-head workflow `52368555078` completed successfully with all five jobs passed: source validation, PostgreSQL migration tests, Shopify migration, Shopify Vault runtime, and Shopify OAuth E2E. PR remains open and unmerged.
- PR #148 current head is `9cf5ec26496fd57032c3c78f7503cbf84760dff5`. Exact-head source workflow `52367566034` passed all five jobs, including PostgreSQL migration tests; browser-worker workflow `52367566203` passed. The branch now includes `20261228010000_append_only_provider_attestations.sql`, creating append-only provider attestation and revocation tables, role-gated INSERT triggers, and a common active-evidence predicate used by claim and handoff paths. The attestor and revoker roles remain NOLOGIN; there is no provisioned issuer/revoker runtime, credential custody, staging rehearsal, or independent review. Reviews and inline review threads remain empty. CI does not establish production authorization.
- PR #153 current head remains `741eeb1874aa2a7ac341848c5474cb74fe4b8216`; exact-head source workflow `52280993530` passed all five jobs. A further review comment records that a generic `service_role` identity plus caller-supplied JSON and a paid `store_orders` row does not prove that the caller is the trusted Paystack verifier or protect the paid-order transition from other service-role writers. The production catalog audit had no user-defined `store_orders` trigger and `service_role` held UPDATE privilege. A narrowly scoped verifier boundary and immutable server-side verification evidence remain required. Do not count these candidate receipts as proof of live collected revenue.
- Current repository-scoped open PR inventory remains 54. Critical PRs #145, #148, #153, #146, #149, #150, #154, #155 and #156 remain open and unmerged. Requested security reviews are not submitted reviews; #148 and #153 still return zero review submissions and zero inline review threads.
- No PR was merged. No production migration, Edge Function deployment, schedule/queue change, Vercel promotion, live payment, email/outreach, application submission, paid upgrade or FuelLinkAI-Project action was performed. Production remains **NOT READY**.



## Verification of latest ledger commit and live schema — 28 December 2026

- Ledger commit `0022273e2fe699e2bf0ed92d57ccfc7a2ae1ddec` exact-head workflow `52369788310` completed successfully. All five jobs passed: `validate-source`, `postgres-migration-test`, `validate-shopify-vault-runtime`, `validate-shopify-migration`, and `validate-shopify-oauth-e2e`.
- A fresh repository-scoped open-PR search still returns **54 open PRs**. PRs #145, #148, #153, #146, #149, #150, #154, #155, #156 and #119 remain open/unmerged; mergeability metadata is not approval or security validation.
- Fresh submitted-review queries returned **zero submitted reviews** on each of the nine critical PRs above. PR #148 and #153 also have zero inline review threads. Team reviewer requests remain outstanding, not completed reviews.
- Supabase project `gecptrxvdjwdtlktmmry` is `ACTIVE_HEALTHY`, PostgreSQL 17.12.0.002. Fresh read-only schema query returned 154 applied migrations, latest `20261225002058`, and confirmed the source-reservation table, provider-attestation table, provider-revocation table and `velora_check_provider_attestations` RPC are all absent. `global_revenue_ledger` exists; no fresh row count was obtained in this query.
- Supabase function inventory continues to show the deployed functions as ACTIVE. This status is not a source-parity or authorization audit. The 22 path gaps and three repository-only paths recorded above remain the last complete path-reconciliation evidence; no production function was changed.
- No production changes or paid actions were performed. Production remains **NOT READY**.


## Exact-head CI refresh — 28 December 2026, approximately 20:50 WAT

- PR #145 advanced to head `bb1d8219aea84d0e9d4286d7c7026481489c703c`. Exact-head workflow `52370045069` completed successfully; all five jobs passed: `validate-source`, `postgres-migration-test`, `validate-shopify-vault-runtime`, `validate-shopify-migration`, and `validate-shopify-oauth-e2e`. Both Vercel status contexts are successful. PR remains open and unmerged; submitted reviews remain zero.
- PR #148 remains open at `9cf5ec26496fd57032c3c78f7503cbf84760dff5`; exact-head source validation `52367566034` and browser-worker validation `52367566203` passed. Both Vercel contexts are successful. Independent security review, a provisioned issuer/revoker, isolated credential custody, and staging issuance/revocation proof remain outstanding. No production migration or credential provisioning occurred.
- PR #153 remains open at `741eeb1874aa2a7ac341848c5474cb74fe4b8216`; exact-head source validation `52280993530` passed all five jobs. Both Vercel contexts fail with the Hobby build-rate-limit destination. A review comment was added (GitHub comment `8161973676`) explaining that a project-wide `service_role` identity and caller-supplied evidence JSON do not independently prove execution by the Paystack verifier. A verifier-only database authority or independently verifiable assertion, protecting both the paid-order transition and receipt verification, remains necessary. Do not treat candidate receipts as independently trusted collected revenue.
- PR #149 (`53e8d9bbea4e8556c7fedfa642309a4a748f118d`), #154 (`6f9178cef0d7a9ac215eae4b2b500ba1f9a289f9`), and #155 (`effc152d15f50b5204e049690887061226156726`) each have successful exact-head source-validation runs. Their Vercel contexts are successful on #149 and rate-limited failures on #154/#155. Dependency comparisons still show #149 → #154 as 4 commits ahead/0 behind and #154 → #155 as 3 ahead/0 behind. Preserve this review order; do not merge the divergent duplicate-migration alternative #156 with #149.
- PR #156 exact-head source validation passed; its Vercel contexts remain rate-limited failures. PR #146 exact-head source and browser-worker validation passed; PR #150 exact-head source validation passed. Their Vercel contexts remain rate-limited failures. These CI results do not resolve their respective review and production-evidence gates.
- All refreshed critical PRs remain open and unmerged. No merge, production migration, function deployment, schedule/queue mutation, Vercel promotion, live payment, external outreach, application submission, paid upgrade, or FuelLinkAI-Project action occurred. Production remains **NOT READY**.

## Late-evening exact-head and production read-only refresh — 28 December 2026, approximately 20:55 WAT

- PR #145 current head 3a586f67f136bb2997a865eec2294a179a935aa6 passed exact-head source-validation workflow 52370746353. All five jobs passed: source validation, PostgreSQL migration tests, Shopify Vault runtime, Shopify migration, and Shopify OAuth E2E. Both Vercel contexts are successful. PR remains open/unmerged; no submitted reviews.
- PR #148 advanced to current head 0182704423c7fcb36cce18450c7447f1f4c56d43. Exact-head source-validation workflow 52371323727 passed all five jobs, including PostgreSQL tests for the provider-attestation migration and immutable attestor/revoker role boundary. Browser-worker workflow 52371323747 also passed. Both Vercel contexts are successful. These tests use synthetic fixtures; there is still no independently authenticated provider issuer runtime, isolated credential custody, staging issuance/revocation rehearsal, or independent security review. The PR remains open/unmerged.
- PR #153 remains at 741eeb1874aa2a7ac341848c5474cb74fe4b8216. Its exact-head source workflow 52280993530 passed all five jobs, but both Vercel contexts remain failed at the Hobby build-rate-limit destination. The database trust-boundary blocker is unchanged: shared service_role authority and caller-authored evidence do not prove a trusted Paystack verification path, and the paid-order transition is not protected from other service-role writers.
- A fresh Supabase function inventory returned 72/72 ACTIVE, with 40 configured verify_jwt=true and 32 configured verify_jwt=false. This is status/configuration inventory only, not source parity or endpoint security proof. The previous recursive repository-tree comparison remains the latest source-path audit: 22 deployed slugs without matching source paths and three repository-only paths; content/hash parity and endpoint-specific auth review remain incomplete.
- A fresh read-only production count returned 0 global_revenue_ledger rows, 0 paid store_orders, and 10 pending orders. No collected Paystack revenue is established.
- A fresh rolling 24-hour cron aggregate returned 3,489 runs: 2,593 succeeded and 896 failed. Per-job failure review shows the last recorded failures for the largest affected jobs clustered around 16:24–16:56 UTC, while later successful runs continued through 19:50 UTC. Examples: velora-uk-procurement-process-2m recorded 177 failures / 543 successes; velora-global-work-application-queue-5m 92 / 196; velora-requeue-verified-application-preparation-5m 72 / 216; and velora-reconcile-stale-email-sends-5m 72 / 216. This demonstrates recovery activity after a concentrated failure period, not verified root-cause resolution or sustained reliability.
- No production migration, Edge Function deployment, schedule/queue mutation, Vercel promotion, payment mutation, live outreach, application submission, paid upgrade, or FuelLinkAI-Project action was performed. Production remains NOT READY.



## Afternoon/evening continuation — 28 December 2026

- PR #148 advanced from the previously recorded provider-attestation implementation to documentation-correction head `0182704423c7fcb36cce18450c7447f1f4c56d43`. Exact-head source-validation workflow `52371323727` and browser-worker workflow `52371323747` both completed successfully. The latest submitted-review and inline-thread queries still return zero. The attestor/revoker roles remain NOLOGIN and there is still no independently verifiable issuer/revoker runtime, isolated credential custody, or staged recovery/rollback evidence. CI success does not authorize merge or production claims.
- PR #153 remains open at `741eeb1874aa2a7ac341848c5474cb74fe4b8216`; exact-head source-validation workflow `52280993530` completed successfully. A fresh source review of the migration and regression test confirms the core trust-boundary gap: the test creates a `store_orders.status='paid'` row before switching the test's stubbed `auth.role()` GUC to `service_role`; it does not prove a trusted PostgreSQL principal or Paystack verifier identity. The migration checks caller-supplied JSON and the already-paid order but does not guard the paid-order transition. Both Paystack Edge Functions still use the shared service-role client to update `store_orders` and write the ledger. Generic service-role writers therefore remain inside the same trust boundary. A verifier-only identity or cryptographically authenticated server-side assertion must protect both the paid-order transition and verified receipt write; generic service-role callers must fail negative tests. No credentials or production schema were changed.
- The current PR #153 source still verifies Paystack live transaction details in its webhook/verification handlers before using the shared service-role client. This application-level verification is useful, but it does not constrain other Edge Functions holding the same credential. The existing test's simulated JWT role setting is not an independent identity test.
- PR #145 ledger branch advanced to `3a586f67f136bb2997a865eec2294a179a935aa6`; exact-head source-validation workflow `52370746353` completed successfully. This entry is being added as a new documentation-only commit; that new commit requires its own exact-head workflow check before CI can be claimed for the updated ledger.
- PR #148 and #153 remain open/unmerged. No production migration, Edge Function deployment, provider credential provisioning, queue/scheduler mutation, Vercel promotion, live payment, external outreach, application submission, paid upgrade or FuelLinkAI-Project action occurred. Production remains **NOT READY**.



## Vercel deployment-state correction — 28 December 2026

GitHub's Vercel status contexts reported `success` for the latest PR #145 and #148 commits, but read-only deployment inspection shows that these were not successful previews:
- PR #145 commit `4be09c7f3f45a5dbe7865d7ebcf3b4c7211bb5f3`: both linked projects returned deployments in `CANCELED` state (`dpl_Gf23pT9dJX3N2zZbPNKEVdtjt6qR` and `dpl_72EacAwn1hWHgp9bPNoV2anTZ139)); Vercel reports the Ignored Build Step command returned exit code 0.
- PR #148 commit `0182704423c7fcb36cce18450c7447f1f4c56d43`: both linked projects likewise returned `CANCELED` deployments (`dpl_ETpwGz5kzM4Yu56dKi1oxyCVPZRc` and `dpl_HBgVjwgMwC6bbXXnboKq2hSkZA6T`) for the same ignored-build-step reason.
- PR #153 commit `741eeb1874aa2a7ac341848c5474cb74fe4b8216`: neither linked project returned a deployment for that commit; GitHub Vercel status contexts remain failed with the Hobby build-rate-limit destination.

Therefore, treat Vercel GitHub status `success` as a status-context result only, not proof of a READY preview. The current-main/PR preview deployment gate remains unmet. No build-step configuration, project setting, quota, or deployment was changed.


## Continuation verification — 28 December 2026, approximately 21:05 WAT

- PR #145 current head `b08f07a164e68c12b1ab48e0f2cd3b0f9d81f592` has exact-head workflow `52373017952` completed successfully. All five jobs passed: source validation, PostgreSQL migration tests, Shopify migration validation, Shopify Vault runtime validation and Shopify OAuth E2E. Both Vercel GitHub status contexts report success; this is not, by itself, proof that either preview deployment reached READY. PR remains open and unmerged.
- PR #156 current head `80a995bbf7ee780b66c96dc819928ba30ea80a49` has exact-head workflow `52372669906` completed successfully. All five jobs passed, including scheduled source-rights checks, atomic reservation PostgreSQL tests, Shopify migration/Vault checks and OAuth E2E. PR remains a draft, open and unmerged, based on #119. It is an alternative to the #149 reservation migration path; do not merge both or apply duplicate migration blobs.
- Fresh read-only production counts returned 0 global revenue ledger rows, 0 verified receipts, 0 reported receipts, 0 paid store orders and 10 pending store orders. No collected revenue is evidenced by these records.
- Fresh review-submission and inline-thread checks for PRs #119, #145, #148, #153 and #156 returned zero submitted reviews and zero inline threads on each. Requested team reviews are not independent approvals.
- No production migration, Edge Function deployment, scheduler/queue mutation, Vercel promotion, live payment, outreach, application submission, paid upgrade or FuelLinkAI-Project action occurred. Production remains **NOT READY**.


## Exact-head CI continuation — 28 December 2026, approximately 21:10 WAT

- PR #169 current head `456c5cfbb1efc1ca19d835c6eccbc6779a7ad263` completed exact-head workflow `52381318038` successfully. All five jobs passed: source validation, PostgreSQL migration tests, Shopify migration validation, Shopify OAuth E2E and Shopify Vault runtime. The AfDB URL boundary, credential/port rejection and manual-redirect safeguards are covered by the source contract tests. This PR is a draft follow-on based on #119; it must not be merged independently of the source-rights preflight dependency. Independent security review remains outstanding.
- PR #167 current head `f8502de9dc44161ba94f8a30df735dbd0a720697` completed exact-head workflow `52381934447` successfully. All five jobs passed. The source job explicitly passed both the Velora lifecycle AI agent type-check and the lifecycle stage-contract tests. The seven specialist stages share the global no-CV-filtering policy. The PR remains draft and unmerged pending independent security review.
- Review-submission and inline-thread checks for PRs #167 and #169 returned no submitted reviews and no inline review threads. Requested team review is not an approval.
- Both changes are repository/CI-only. No production migration, importer invocation, source registry mutation, opportunity ingestion, deployment, queue/scheduler change, external outreach, application submission, payment action or paid upgrade occurred. Production remains **NOT READY**.


## Deployed-only revenue endpoint security finding — 28 December 2026

A read-only Supabase Edge Function inventory/source inspection confirms that deployed function `velora-referral-revenue-engine` is ACTIVE at version 2, with `verify_jwt=false` and deployed source hash `9cb63715c61d2d27bb4a9365c9b7edf69e3e59b14303738597a489286bd6344b`. Its source does perform custom bearer-token validation using `auth.getUser` and restricts the actor to the configured workspace owner, so `verify_jwt=false` alone is not the finding.

The material defect is the `record_revenue` action: it accepts a caller-supplied positive amount, payment reference and arbitrary HTTPS evidence URL, then inserts a `global_revenue_ledger` row with `entry_type='receipt'`, `status='verified'`, caller-selected payment reference/evidence URL, and `verified_at`/ `verified_by` set from the current request. No Paystack server-to-server verification or independently verifiable payment assertion is performed in this action. Its dashboard then counts such rows as verified receipts. Consequently, this endpoint can manufacture a “verified” receipt record from untrusted request data and must not be used as proof of collected revenue. The current repository main branch has no `supabase/functions/velora-referral-revenue-engine/index.ts` path, so there is no tracked source file to patch safely without first restoring and reviewing the complete deployed implementation.

The endpoint's `create_prospect` and `update_prospect` actions are owner-gated; the latter requires a documented contact basis before `approved_to_contact`, and requires an HTTPS evidence URL plus external reference for a `won` status. These controls do not remediate the receipt trust flaw. Do not disable or overwrite the deployed endpoint as a shortcut: recover its full source and consumers, add a fail-closed receipt path that requires a database-verifiable Paystack assertion, test the payment lifecycle and idempotency, and obtain independent security review before any deployment.

This is a read-only source inspection. No revenue rows, payment records, secrets, production functions, database objects, schedules, queues, deployments, or external communications were changed. This finding reinforces the existing payment trust-boundary blocker on PR #153; it does not establish collected revenue. Production remains **NOT READY**.


## Additional deployed-only function review — 28 December 2026

Read-only inspection of four more deployed-only Edge Functions found the following:

- `velora-scheduled-application-preparer` v16 (`verify_jwt=false`; custom `secret:velora_scheduler` authentication) is fail-closed on both the `VELORA_APPLICATION_PREPARATION_PAUSED` secret and the owner's `velora_application_preparation_is_enabled()` setting. It claims through the dedicated preparation RPC, verifies owner/workspace and private CV path, and requires a recently checked `verified_open` source before calling an AI provider. The prompt prohibits fit-based exclusion, fabricated facts, browsing, submission, outreach and commitments. Successful output is saved as **Ready for review**, not submitted. This is a positive control review, not proof that the scheduler is enabled or the queue is healthy; prior production inventory reports the preparation worker disabled and 2,107 jobs deferred.
- `velora-grantsgov-eligibility-retry` v1 (`verify_jwt=false`; custom scheduler-secret authentication) defaults to dry-run, caps each batch at 10, and verifies the official Grants.gov ID, opportunity number and title before saving evidence. Saved results explicitly leave eligibility `unassessed`, do not change current-open verification, and do not submit applications. Its mutation path is conditional on explicit `dry_run=false`. No invocation was made.
- `velora-south-africa-etenders-discovery` v2 (`verify_jwt=false`; custom scheduler-secret authentication) writes imported tender candidates with `source_verified=false`, `eligibility_status=unknown`, and current-open verification false; its next action directs a human to verify the official portal and supplier requirements. It polls only the current UTC date, sequentially, up to 20 pages of 100 releases; therefore it must not be described as complete national tender coverage. A transient fetch/parse/database failure also disables the source registry and marks it degraded; retry and recovery behavior should be reviewed before expanding its schedule. No importer was invoked.
- `velora-platform-connection` v2 (`verify_jwt=false`) performs custom bearer-token validation with `auth.getUser`, restricts workspace access to owner/admin, uses short-lived hashed one-time OAuth state and PKCE, consumes state atomically, checks granted required scopes, and delegates token storage/read/revocation to dedicated database RPCs. Its provider endpoint configuration enforces HTTPS and uses `redirect: "error"` for token, identity, test and revoke calls. However, it does not enforce an explicit provider-host allowlist in the function itself; this is a configuration-integrity/SSRF review item for the secret-managed `VELORA_OAUTH_PROVIDERS` map, not evidence of a currently exploitable user-controlled URL. Provider configuration and stored credentials were not accessed or changed.

These source checks improve endpoint-level understanding but do not close the 21 deployed-only source parity gap. The deployed code has not been copied into `main`: doing so without reconstructing complete versions, auxiliary files, shared dependencies, configuration, consumers, schedules and CI would create a misleading partial restoration. No production function, invocation, schedule, queue, token, database row, deployment, or external provider was changed. Production remains **NOT READY**.


## Additional scheduler, trigger and UK procurement review — 28 December 2026, approximately 23:00 WAT

Read-only production inspection added the following evidence:

- The seven-day `cron.job_run_details` aggregate shows recurring failures across active jobs: review-job enqueue (job 8) 101 failed / 571 succeeded; Grants.gov discovery (job 9) 89 / 583; sector-opportunity pipeline sync (job 18) 100 / 572; global source connector (job 29) 88 / 584; UK procurement response processor (job 28) 518 / 4,522; application queue (job 16) 251 / 1,765; source verifier (job 14) 174 / 1,474; Grants.gov detail enrichment (job 10) 191 / 1,529; and CanadaBuys triage refresh (job 34) 101 / 385. Counts are from the retained seven-day run history and are not necessarily unique incidents. Recent samples for jobs 8, 10, 14, 16, 18, 28 and 34 showed successful executions, including the opportunity sync completing in roughly 18–25 seconds and review enqueue in roughly 43–62 seconds. This is evidence of recent recovery, not proof of sustained reliability.
- `pg_stat_statements` now reports 789 calls to `velora_sync_sector_opportunities_to_revenue_pipeline()`, 9,645,673 ms cumulative execution, 12,225 ms mean and 91,828 ms maximum. These are cumulative statistics since the database stats reset, not a seven-day or 24-hour measure. The function remains a priority for staging EXPLAIN/BUFFERS and concurrency testing.
- The `sector_source_runs_sync_global_history` trigger is an AFTER INSERT OR UPDATE row trigger. Its function returns immediately for nonterminal states; for terminal states it upserts one `global_discovery_run_history` row by the source-run ID. The target has a primary key on `id` and supporting organization/time, organization/source/time and creator indexes. The live function definition shows no unbounded query or scan. The available `pg_stat_statements` row for trigger DDL is only two calls / 7.82 ms and does not measure per-row trigger execution; therefore it cannot establish trigger cost. Recent data shows 4,267 source runs updated in seven days, 4,204 terminal, with 432 terminal rows updated during the last 24 hours. Do not attribute the distributed statement timeouts to this trigger without direct timing/lock evidence.
- Deployed-only `velora-uk-procurement-discovery` v2 (hash `cb6a0252affd697d02ca3ab5eaee7aeab4e28018c55d6dcbfc7c06c17914c005`) uses custom scheduler-secret auth. It fetches the official UK Find a Tender and Contracts Finder OCDS feeds sequentially, validates pagination hosts against the two official domains, limits each feed to three pages, retains OGL v3 attribution and stores imported notices as current-status-unverified and eligibility-unknown with no automatic bid submission. It creates per-feed source-run records and idempotent duplicate keys. Two operational risks remain: a failed fetch/parse/write disables that source registry record without an automatic recovery path; and the three-page cap reports `has_more` but does not persist a continuation cursor. Because the query window is only the preceding 24 hours, more than 300 releases for a feed in that window could leave later pages uncollected after the next window advances. This requires a rights-safe, resumable cursor/backfill design and tests before increasing scope. No importer invocation was made.
- No production schedule, trigger, function, table, index, queue, registry row, or source data was changed. No migration, deployment, external submission, payment, outreach, paid upgrade, or FuelLinkAI-Project action occurred. Production remains **NOT READY**.


## Late-night scheduler failure and preview confirmation — 28 December 2026, approximately 23:03 WAT

- A fresh rolling 24-hour `cron.job_run_details` query found the latest failure for sampled jobs 8, 10, 14, 16, 18, 28 and 34 was explicitly `job startup timeout`. Their latest failures clustered from 16:42 through 16:56 UTC. The respective 24-hour counts were: job 8, 34 failures / 62 successes; job 10, 64 / 224; job 14, 55 / 233; job 16, 92 / 196; job 18, 34 / 62; job 28, 177 / 543; and job 34, 35 / 61. Each sampled job subsequently recorded successful runs. The daily South Africa eTenders job 36 recorded one success and no failures. This strengthens the hypothesis of a concentrated pg_cron startup/platform incident rather than a single shared application SQL defect; it is not a verified root-cause analysis. No schedule changes were made.
- The exact new ledger commit `7e22efe854419283855713a5d54b15c7fed76752` was inspected in both linked Vercel projects. Both preview deployments were **CANCELED** because the Ignored Build Step command returned exit code 0. GitHub has no exact-head workflow run for this commit yet, and both Vercel status contexts were pending at the time of inspection. The deployment cards therefore do not constitute a READY preview or successful build. PR #145 remains open/unmerged; the latest PR metadata reported mergeable=false and no submitted reviews.
- No build-step configuration, Vercel project setting, quota, production deployment, cron schedule, function, migration, data, queue, payment, or external communication was changed. Production remains **NOT READY**.


## Deployed action dispatcher review — 28 December 2026, approximately 23:10 WAT

Read-only source review of deployed `velora-action-dispatcher` v7 (SHA `bca18018895523f7869b08fa9ddef9e462450137f6bbe7305209cfcb37b7ddd8`):

- The endpoint uses platform JWT validation and independently calls `auth.getUser`; email-send and portal-submit execution also requires the authenticated user to own the organization and the action request to have `status='approved'`. It refuses repeat execution when `executed_at` is already set.
- Portal submission does not execute an ATS/portal adapter. If a connector is marked verified and supports submit, the function still returns 501 because no executable adapter is registered; otherwise it creates an `awaiting_human` manual-handoff attempt. This is a safe limitation.
- Gmail sending reads a workspace Gmail refresh token from encrypted DB columns, decrypts it with `GMAIL_TOKEN_ENCRYPTION_KEY`, and sends through Gmail. The source hardcodes the mailbox identity `odorhenry56@gmail.com` when selecting the connected account. This is a maintainability/tenant-configuration defect: workspace mailbox selection is not general and must not silently be treated as a generic connected mailbox.
- The email path checks `email_enabled` but does not independently validate `approval_required_for_external_messages`, `requires_human_approval`, `approved_by` or `approved_at`. It relies on the mutable status string `approved`. The policy table has `max_auto_emails_per_day`, but this path does not inspect it; whether that cap applies to explicitly human-approved one-off actions must be defined and enforced consistently. Do not equate the manual path with the separate auto-sender.
- A concurrency/idempotency gap exists: two simultaneous requests can both read an approved action with null `executed_at`, both send to Gmail, and only then update the action as executed. The unique index on `(organization_id,idempotency_key)` does not by itself serialize dispatcher execution. A durable atomic claim/lease or unique execution record must be acquired before the external side effect, with explicit `send_uncertain` reconciliation and no blind retry when provider acceptance is ambiguous.
- Gmail thread sync also runs under owner authorization and moves threads to `needs_human` after inbound messages. It fetches up to 50 stored provider thread IDs and skips messages from the configured sender. It does not itself send messages.
- Read-only production state: 0 communication-policy rows currently have `email_enabled=true`; 3 have `approval_required_for_external_messages=true`. There are 0 approved-but-unexecuted action requests, 6 executed requests, and 0 observed approved rows with a contradictory non-null `executed_at`. Thus the identified dispatch defects are latent risks, not evidence that unapproved mail was sent. Existing email auto-send remains disabled with daily limit zero.
- No Gmail token, mailbox content, recipient, message body, action payload, or secret was read. No endpoint was invoked. No production action, email, function, schedule, queue, database record, migration, deployment, or configuration was changed.

Disposition: recover this deployed source into the repository only after full path/consumer/history reconciliation; then add an atomic execution-claim design, immutable approval attestation checks, configurable workspace mailbox identity, explicit manual-versus-automated quota semantics, and concurrency/uncertain-send tests. Independent security review and staging replay tests are required before deployment. Production remains **NOT READY**.


## Exact-head validation and source review refresh — 29 December 2026, 00:12 WAT

Fresh GitHub checks confirm the following pull requests remain open and unmerged. All requested team-review metadata currently lists `velora-security-reviewers`; no independent security approval is established by the connected-account reviews or generic comments.

- PR #176 head `257eb03c15fde3150de160ae91609ca9a7e16369`: source validation run `52402058077` completed successfully; all five jobs passed (source validation, PostgreSQL migration tests, Shopify migration, Vault runtime and OAuth E2E). The push-triggered validation run `52402053142` also passed.
- PR #187 head `d9152a88943d02eba304e11ba511fd0ef6aeb540`: source validation `52397415822` and action-approval/audit `52397415792` passed. Its migration revokes EXECUTE on the caller-supplied `record_sector_source_run` RPC from PUBLIC, anon, authenticated and service_role. A default-branch code search found no direct RPC callsite; that is not a complete inventory of deployed consumers or historical callers. Production migration remains unapplied.
- PR #192 head `8d4e1a5523b5351a98d1c0081a640de9679ee964`: source validation `52402099506` passed all five jobs; action-approval/audit `52402099386` passed. The Grants.gov reconciler now reports `ok:false` if any row write fails. Source review confirms it retains exact ID/number/title matching and conservative status mapping. The restored South Africa eTenders importer keeps records `source_verified=false` and eligibility unknown; its bounded 429/5xx retry helper caps waits at 30 seconds and fails other 4xx responses. This source is not deployed or executed by this review.
- PR #194 head `a9cebf3d2f33bc6bc9efc7cc094c61d68e27513a`: source validation `52400406942` passed all five jobs; action-approval/audit `52400406821` passed. The source-only fix rejects referral receipt creation until independent Paystack verification exists. The live deployed endpoint has not been replaced by this PR and remains a production risk.
- PR #148 head `0182704423c7fcb36cce18450c7447f1f4c56d43`: source validation `52371323727` and browser-worker validation `52371323747` passed.
- PR #153 head `741eeb1874aa2a7ac341848c5474cb74fe4b8216`: source validation `52280993530` passed. The shared service_role payment-verification trust boundary remains unresolved.

The workflow job endpoint was inspected for the latest #176, #187, #192 and #194 runs; each listed source-validation run has all five jobs completed successfully. PR metadata reports all six PRs open, unmerged and mergeable at this check; mergeability is not security approval. No PR was merged. No production migration, Edge Function deployment, source ingestion, schedule change, payment, email, application submission, paid upgrade or external outreach was performed. Vercel's daily deployment quota continues to block preview deployment. Overall production decision remains **NOT READY**.


## Completion-ledger validation and dependency-head reconciliation — 29 December 2026, 00:20 WAT

- The ledger update commit `8b04bc6157a8ec9697d4d99a8aee58719b58df90` completed exact-head source validation run `52406230817`; all five jobs passed: source, PostgreSQL migration, Shopify migration, Vault runtime and OAuth E2E. PR #145 remains open, unmerged and mergeable at this check.
- Rechecked source dependency branches. PR #176's base branch #170 has advanced from `4eaf7c370d00ef8223d38ebab2a2278b4c3f482f` to `7ffb26876248d4150542e73f9ca310a288a2755c` by one commit affecting only `.github/workflows/site-validation.yml`. PR #176 head validation remains green, but its base is now one commit behind the dependency branch. Do not treat it as fully current with #170; reconcile/retest before merge.
- Source-rights branches remain deliberately unreconciled: #156 is eight commits ahead of #119's rights-preflight branch and contains the same atomic-reservation migration blob as #149, while #154/#155 are stacked downstream of #149. Do not merge both #149 and #156 or replay the same migration twice. Independent review should select one consolidated path after comparing concurrency tests and dependent source changes.
- No merge, rebase, migration, deployment, production source run, schedule change, payment, email, application submission or paid upgrade was performed. Vercel preview quota and independent review remain outstanding. Production remains **NOT READY**.


## Review-provenance correction and refreshed ledger validation — 29 December 2026

- Exact-head validation for the preceding ledger commit `7386e9455cd52646c7bf1e2aeddeb0c8247d088e` completed as workflow run `52406881179`; all five jobs passed: source validation, PostgreSQL migration tests, Shopify migration, Vault runtime and OAuth E2E.
- A fresh review-record audit of PRs #145, #148, #153, #170, #176, #187, #192 and #194 found that every returned APPROVED review was authored by the repository owner's account `henrybaby0022`. The COMMENTED reviews on #192 were also by that account. These records are not independent security review and must not be represented as such. The `velora-security-reviewers` team request remains outstanding on the security-sensitive PRs; a review request is not an approval.
- PR #176 was retargeted to the updated #170 geography-provenance branch at `7ffb26876248d4150542e73f9ca310a288a2755c`. Its previously successful validation run `52402058077` predates the base change and does not validate the retargeted PR against the new base. Fresh validation is required before merge. The PR head remains `257eb03c15fde3150de160ae91609ca9a7e16369` at this check.
- The ledger's latest exact-head workflow does not imply production readiness. No PR was merged; no production migration, Edge Function deployment, source ingestion, schedule change, payment, email, application submission, paid upgrade or external outreach was performed. Independent security review, staging evidence and the documented trust-boundary fixes remain release gates. Production remains **NOT READY**.



## Paystack/Vault dependency and CI workflow consolidation refresh — 29 December 2026, 09:36 WAT

- Refreshed PR #214: head `087a5e1408b57b945a3c4728e32b2af0400c76bd`; exact-head pull_request source-validation run `52476693419` completed successfully. PR remains draft/open/unmerged, with no submitted reviews and `velora-security-reviewers` requested.
- Confirmed PR #214 is based on PR #213's branch `fix/restrict-service-role-vault-access`, not `main`. PR #213 remains open/unmerged and is seven commits ahead of main with no commits behind. PR #213 supplies the Vault service_role isolation migration and associated tests; these files are not in PR #214's changed-file list. Therefore #214's green run is a stacked validation, not proof that Paystack is independently integrated against main. Preserve the dependency and require a consolidated, exact-head validation after the stack is reconciled; do not retarget or merge blindly.
- PR #218's workflow uses an all-target pull_request branch filter (`'**'`), read-only `contents: read`, and `persist-credentials: false` on all five checkout steps. Its exact-head run `52475802822` passed all five jobs. PR #196 uses a finite target-branch allowlist and also has all five checkout steps hardened; its latest exact-head run `52482599311` passed all five jobs. Both remain open; #218 is draft and #196 is not. Their workflow definitions conflict on the target-branch policy. A single independently reviewed workflow change must be selected and validated; do not merge both versions or merge merely to test trigger behavior.
- PR #196's returned approvals are from `henrybaby0022`, the repository owner's alternate account, and do not constitute independent review. PR #218 and #214 have no submitted reviews. Team review requests remain outstanding.
- No PR was merged; no production migration, Edge Function deployment, Vault secret change, Paystack secret provisioning, live payment, Vercel deployment, outreach, or paid action was performed. Staging migration/rollback, provider test-mode delivery and signature-header confirmation, independent security review, and deployment safeguards remain mandatory. Production remains **NOT READY**.



## Paystack paid-order deletion guard and exact-head verification — 29 December 2026, 09:45 WAT

- Source review of PR #214 found the new `store_orders` integrity trigger guarded INSERT and UPDATE but not DELETE. Because a shared service-role caller may have table DELETE capability in production, a paid order could potentially be deleted while its verified receipt and fulfilment evidence remained, undermining the intended immutable payment record.
- Added a fail-closed DELETE branch to `public.guard_store_order_payment_transition()`: paid orders cannot be deleted and must use a separately verified refund/reversal workflow. Extended the trigger to fire on DELETE. Added a database regression case that grants DELETE in the disposable fixture, executes as `service_role`, and asserts the paid-order delete is rejected.
- Changes are on PR #214 branch `fix/paystack-provider-signed-atomic-receipts`, exact head `f011b16182887f0d75b7b45daa146466d281c65c`. Exact-head pull_request validation run [52483885067](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52483885067) completed successfully; all five jobs passed. The Vault runtime job explicitly ran the Paystack signed-webhook proof and atomic order/receipt reconciliation test. Source validation, PostgreSQL migration tests, Shopify migration, Vault runtime and OAuth E2E all passed.
- PR #214 review records are still empty; `velora-security-reviewers` remains requested. PR #214 remains a draft stacked on PR #213, open and unmerged. The successful isolated CI test does not establish production migration, staging rollback, actual Paystack delivery, signature-header compatibility or live cutover.
- The ledger's preceding exact head `0cd61e4d2e5c52deb9df981b6b1b22a63424cff4` also passed exact-head source validation run [52483925462](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52483925462), all five jobs. This validates the documentation branch's CI only.
- This is source/test/documentation work only. No production migration, Edge Function deployment, secret change, live payment, order or revenue mutation, fulfilment, email, application submission, paid upgrade or external outreach occurred. Independent security review and controlled staging/rollback and provider validation remain mandatory. Production remains **NOT READY**.


## Paystack stack and production read-only refresh — 29 December 2026, 09:5x WAT

- The updated ledger head `fdd715909459c72df3e9841a30df32b60db7b481` passed exact-head source validation run [52484326539](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52484326539); all five jobs completed successfully (source validation, PostgreSQL migration tests, Shopify migration, Vault runtime and OAuth E2E).
- PR #213 current head `d32324784db37bf003ef7c39aa389410e3a18083` passed exact-head run [52476375912](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52476375912), all five jobs. Its only commit beyond the earlier base `74845d3f2aa3cc257355e96668878a4347bf709f` modifies `.github/workflows/site-validation.yml` to include the stacked base branch in the pull-request target list. PR #213 remains open/draft/unmerged, review records empty, and `velora-security-reviewers` requested. PR #214 remains dependent on #213; keep the stack intact and require independent review and validation of the reconciled base/head before merge.
- Fresh read-only production SQL returned 10 `store_orders`, all `pending`; `global_revenue_ledger` returned zero rows. Candidate migration versions `20261229120000`, `20261229133000` and `20261229140000` are absent from `supabase_migrations.schema_migrations`. This is a current read-only snapshot only; no migration was applied and no revenue is evidenced.
- PR #214 head `f011b16182887f0d75b7b45daa146466d281c65c` remains draft/open/unmerged. Exact-head run [52483885067](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52483885067) passed all five jobs, including the Vault runtime Paystack signed-webhook atomicity test. PR #214 has no submitted reviews; the security-review team request remains outstanding.
- No production migration, function deployment, secret change, live payment, order/ledger mutation, fulfilment, email, application submission, paid upgrade or external outreach occurred. Staging migration/rollback, actual Paystack test-mode delivery, header compatibility, independent security review and explicit production approval remain mandatory. **PRODUCTION NOT READY**.


## Paystack TRUNCATE privilege bypass — 29 December 2026, 10:0x WAT

- A fresh read-only production privilege audit found `service_role` has `TRUNCATE` on both `public.store_orders` and `public.global_revenue_ledger`. Row-level DELETE triggers do not fire for TRUNCATE, so the paid-order DELETE guard and verified-receipt DELETE guard alone would not protect those tables from bulk clearing. Production also still has the authenticated owner/admin row DELETE policy on the revenue ledger; the candidate verified-receipt row trigger is intended to reject deletion after migration.
- PR #214 candidate migration now explicitly revokes TRUNCATE on both payment-evidence tables from PUBLIC, anon, authenticated and service_role. Its disposable Supabase Postgres test fixture deliberately grants TRUNCATE to service_role before applying the candidate migration and asserts that the privilege is gone afterward. This is a source/test-only correction on PR #214 head `aa541c2cccdafcb7c58795dc8eeb839ce03d0184`.
- Exact-head CI for this new head has not yet appeared; no pass is claimed. The preceding PR #214 head `f011b16182887f0d75b7b45daa146466d281c65c` passed run [52483885067](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52483885067), all five jobs, but that run predates this TRUNCATE correction.
- The prior completion-ledger head `1feb59a233134a3442144a94f9ea4f7ab252bb9f` passed exact-head run [52484566363](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52484566363), all five jobs. This validates the prior ledger revision only.
- No production grant/revoke, migration, deployment, secret change, payment, ledger mutation, fulfilment, email, application submission, paid upgrade or outreach occurred. Independent security review, staging migration/rollback, provider test-mode and header validation, and explicit production approval remain mandatory. **PRODUCTION NOT READY**.


### Fulfilment-table TRUNCATE privilege extension

- The same production privilege query also found `authenticated` and `service_role` have `TRUNCATE` on `public.store_order_fulfilments`. This bypasses RLS and row-level controls and could clear fulfilment queue/evidence.
- Extended the PR #214 migration revocation to `store_order_fulfilments` as well as `store_orders` and `global_revenue_ledger`, revoking from PUBLIC, anon, authenticated and service_role.
- Extended the isolated fixture to grant TRUNCATE on fulfilments to authenticated and service_role before migration, then assert neither role retains it. Latest PR #214 head is `13e3f9ca68752c2cfdb28f528ed50dd77b6bfc29`; exact-head CI has not appeared yet. The earlier head `aa541c2cccdafcb7c58795dc8eeb839ce03d0184` run `52486382856` was still in progress at this update and predates the fulfilment-table extension.
- No production privileges were modified. All three table revocations remain candidate code pending exact-head CI, independent review and staged migration/rollback.


### TRUNCATE fixture correction and current validation — 29 December 2026

- The first exact-head run after adding the TRUNCATE regression fixture, [52486382856](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52486382856), failed in the Paystack Vault runtime test because the fixture's ledger grant accidentally included INSERT and UPDATE along with TRUNCATE. The failure was in test setup, not a migration syntax or TRUNCATE assertion failure.
- Corrected the fixture to grant only TRUNCATE on `global_revenue_ledger`, preserving the test's assertion that shared `service_role` cannot directly insert/update ledger rows. Also extended the test to model production TRUNCATE grants on fulfilments for both authenticated and service_role.
- Latest PR #214 head: `846aaefb0588e9d338166c177be1da78746bf135`. Exact-head run [52486602189](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52486602189) is queued; no pass claimed. Prior head `13e3f9ca68752c2cfdb28f528ed50dd77b6bfc29` has run `52486525440` in progress and includes the same overbroad fixture grant, so it is superseded by the corrected head.
- Candidate migration revokes TRUNCATE on `store_orders`, `global_revenue_ledger` and `store_order_fulfilments` from PUBLIC/anon/authenticated/service_role. This is still source-only; production privilege state remains unchanged pending independent review and staged migration/rollback.


### Consolidated Paystack verifier PR and privilege-regression hardening — 29 December 2026

- PR #214 was closed as superseded. The active implementation is PR #220, based directly on `main`, with a dedicated `NOLOGIN` `velora_paystack_verifier` role. The shared Edge Function `service_role` cannot become a member of the verifier role, read its private secret view, or execute the private verifier core. The public wrapper is executable only by service_role; the core runs as the isolated verifier.
- PR #220 head before the latest test hardening, `ffc30a40b946ddf050780376719a29197e35c06c`, passed source validation run [52491867153](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52491867153) (five jobs) and action audit run [52491867145](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52491867145). Those results predate the current fixture amendment.
- Latest PR #220 head: `ac32fe92f34ea245e6c4c7861f3e296160fc7fed`. The isolated SQL fixture now deliberately grants service_role DELETE on store_orders and grants TRUNCATE plus TRIGGER on store_orders, global_revenue_ledger and store_order_fulfilments to PUBLIC, anon, authenticated and service_role before applying the candidate migration. A post-migration role × table × privilege matrix asserts that all API roles lose TRUNCATE and TRIGGER.
- Exact-head source workflow [52537466778](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52537466778): the PostgreSQL migration test, source validation and Shopify migration jobs have completed successfully; Vault runtime and Shopify OAuth E2E were still running at the last check. Action audit run [52537466989](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52537466989) was still running. Do not claim exact-head CI complete until both runs finish.
- Independent `velora-security-reviewers` approval is still absent. PR #220 remains draft/open/unmerged. The prior PR #214 is closed and must not be merged or separately revived.
- A read-only production SQL privilege query timed out during this update; no fresh production privilege state is claimed. No production migration, privilege change, deployment, secret registration, payment, order/receipt mutation, fulfilment, email, external application, purchase or paid upgrade occurred. **PRODUCTION NOT READY**.


### Exact-head CI completion for consolidated Paystack verifier — 29 December 2026

- PR #220 head `ac32fe92f34ea245e6c4c7861f3e296160fc7fed` passed source validation run [52537466778](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52537466778), all five jobs, including PostgreSQL migration/privilege regression tests, isolated Vault runtime, Shopify migration and OAuth E2E.
- The same exact head passed action approval/audit run [52537466989](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52537466989).
- The expanded disposable-database test confirms candidate revocation of API-role TRUNCATE and TRIGGER privileges after first seeding those grants. It also seeds service_role DELETE on store_orders. This is isolated CI evidence, not a fresh production privilege check or staging result.
- PR #220 remains draft/open/unmerged and independent security review is still outstanding. No production change or provider secret configuration occurred.


### Fulfilment evidence privilege gap and candidate remediation — 29 December 2026

- A fresh read-only production privilege snapshot found `service_role` retained INSERT and UPDATE on `public.store_order_fulfilments`, while authenticated and service_role retained TRUNCATE/TRIGGER grants on protected payment tables; the same snapshot found authenticated INSERT/UPDATE/DELETE grants on `global_revenue_ledger`. The candidate #220 trigger rejects untrusted verified receipts, and the new candidate change specifically removes shared API DML rights from fulfilment evidence.
- PR #220 candidate migration now revokes INSERT, UPDATE, DELETE, TRUNCATE and TRIGGER on `store_order_fulfilments` from PUBLIC, anon, authenticated and service_role. The isolated test seeds those privileges first and checks the complete API-role × protected-table × privilege matrix after migration. The trusted NOLOGIN Paystack verifier retains only the INSERT grant required for atomic webhook fulfilment creation.
- Latest #220 head at this ledger update: `6d80cc9b6edcda0bbb619bed716f13787b2fa74e`. Source validation run [52553897509](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52553897509) and action audit run [52553897397](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52553897397) were still running; do not claim a pass until both complete on the exact head.
- This is a candidate source change only. The production privilege state is read-only evidence; no production grants were changed, no migration was applied, and no Paystack secret was registered. PR #220 remains draft/open/unmerged, and independent security review plus staging/rollback validation remain outstanding. **PRODUCTION NOT READY**.


### Paystack fulfilment privilege test follow-up — 29 December 2026

- The first #220 source run after the stricter fulfilment DML revocation failed one static assertion because the test still expected the earlier TRUNCATE/TRIGGER-only REVOKE text. The PostgreSQL migration job remained in progress at the time of diagnosis; this was a stale source-contract assertion, not evidence of a production change or a database migration failure.
- Corrected the static assertion to require the expanded `REVOKE INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER` statement. Exact PR #220 head is now `7e7dee4d29fd01632a3b4339ff4380d4171eb477`; source validation run [52554123063](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52554123063) and action audit run [52554123003](https://github.com/velora-intelligence-org/velora-intelligence-site/actions/runs/52554123003) are queued. Do not claim a pass until exact-head jobs finish.
- No production grants, migrations, order/receipt records, Paystack secrets or deployments were changed. **PRODUCTION NOT READY**.


### Exact-head test corrections for fulfilment privilege boundary — 29 December 2026

- On prior head `7e7dee4d29fd01632a3b4339ff4380d4171eb477`, PostgreSQL migration tests passed, but the isolated Vault runtime privilege matrix failed because the test incorrectly forbade intended authenticated manual-revenue DML and default fixture INSERT access on `store_orders`. The candidate migration's fulfilment revocation was not the failing condition.
- The regression matrix is now scoped to the intended role boundaries: no API-role DELETE/TRUNCATE/TRIGGER on orders; no API-role TRUNCATE/TRIGGER on revenue; no API-role INSERT/UPDATE/DELETE/TRUNCATE/TRIGGER on fulfilment evidence; and no direct `service_role` INSERT/UPDATE/DELETE on revenue. The static source contract was also corrected to reject the retired Netlify origin in the Paystack initialization/verification functions, which now allow the Vercel production origin.
- Latest PR #220 head `3ab6f3b84f9aea1ae393f5ef3a33bb0ed81d91c0` has no exact-head workflow result visible yet. Do not reuse earlier runs as proof for this commit.
- No production grants, migrations, deployments, orders, receipts, Paystack secrets or emails were changed. **PRODUCTION NOT READY**.


### Live production runtime drift recheck — 2 January 2027

Read-only Supabase inspection of project `gecptrxvdjwdtlktmmry` (region `eu-west-1`, PostgreSQL 17.12, project status `ACTIVE_HEALTHY`) reconfirmed several deployment gaps:

- The deployed `velora-referral-revenue-engine` is ACTIVE version 2. Its `record_revenue` action still accepts a caller-supplied positive amount, payment reference and arbitrary HTTPS evidence URL, then directly inserts a `global_revenue_ledger` row as `entry_type='receipt'`, `status='verified'`, and stamps `verified_at` / `verified_by`. The request does authenticate the user and restricts it to the configured owner; that does not make the supplied payment evidence independently verified.
- The current repository `main` implementation for the same function has already removed manual receipt creation, rejects caller-supplied payment references/evidence for manual revenue entries, and routes ordinary forecast/agreement/invoice entries through the narrow owner-authenticated `velora_record_manual_revenue` RPC. The current source also reads verified receipts through the restricted receipt-list RPC. The live Edge Function has not been deployed from that source.
- The deployed `paystack-webhook` is ACTIVE version 18 and directly queries/verifies Paystack and writes order/fulfilment/revenue records using the shared service-role client. The current repository `main` implementation instead forwards the exact signed request body and Paystack signature to `velora_process_paystack_webhook`; its database migration establishes a dedicated NOLOGIN verifier role, signing-secret registry, signed-payload validation, replay/idempotency controls and protected receipt/order transitions. The production function and schema must be migrated as a coordinated, tested release; deploying the new webhook alone or applying migrations blindly could break payment processing.
- The deployed `velora-opportunity-source-verifier` is ACTIVE version 14 and still uses a direct `fetch(url)` with manual redirect handling plus an application-level hostname/IP filter. The current repository `main` has the pinned HTTPS transport and destination policy merged via PR #324. This current source is not yet reflected in the live function.
- The project inventory lists many active Edge Functions, including separate legacy/duplicate agent function slugs. A fresh migration inventory call and direct SQL read both timed out at the Supabase database connection layer during this check; therefore this update does not assert the exact live migration count or current table row counts.
- Supabase project health issues currently report **Leaked Password Protection Disabled**. Security and performance advisor checks were unavailable, so they provide no clean verdict. No auth setting was changed.
- Project status is `ACTIVE_HEALTHY`, but that only establishes platform availability, not application release readiness.

### Required controlled release sequence

1. Recover reliable read-only database connectivity and export exact production migration history, relevant schema/function definitions, grants, triggers and RLS state.
2. Reconcile the production baseline against the repository migration chain; explicitly resolve any historical rows that would cause the signed-webhook migration's fail-closed guard to abort. Do not delete or silently grandfather payment receipts.
3. Verify Paystack's configured live webhook signing-secret format/key ID and register it through the owner-only Vault RPC only after the database migration is independently reviewed and the provider configuration is confirmed. Never put the secret in source control, logs or chat.
4. Deploy the current `paystack-webhook`, referral revenue engine, and pinned source-verification functions as a coordinated, versioned release after their database prerequisites exist. Keep the existing payment route monitored and have a tested rollback/forward-recovery plan.
5. Validate with controlled provider test events and read-only ledger/order reconciliation. Do not create test revenue in the live ledger or trigger customer fulfilment.
6. Keep automated applications, external email, scheduler activation and other outbound actions disabled until their own provider and authorization gates are independently verified.

No production migration, grant change, Edge Function deployment, secret registration, Auth configuration change, email, payment, application submission, fulfilment, or outreach was performed during this audit. **Release remains NOT PRODUCTION READY.**

### Paystack release sequencing and recovery controls — 2 January 2027

The repository's database-verifier design matches Paystack's current documented modern webhook format: `Paystack-Signature`, a timestamp, one or more `v1=key_id:signature` values, HMAC-SHA512 over timestamp + dot + exact raw body, a 300-second timestamp window, and constant-time comparison. Paystack documents separate test/live signing secrets and continues sending the deprecated `X-Paystack-Signature` while a secret key remains configured. The new repository handler intentionally accepts only the modern header; therefore do not remove or rotate away the existing Paystack secret key until real LIVE deliveries have been observed carrying `Paystack-Signature` and the new handler has verified them. See the [Paystack webhook documentation](https://paystack.com/docs/payments/webhooks/).

**Pre-migration gates (all required):**
- Export the complete production migration history and capture the live definitions/privileges for every object touched by `20270101030000_paystack_database_verified_webhook.sql`. The database connection currently times out, so this gate is NOT MET.
- Confirm a recoverable backup/PITR restore point and rehearse recovery against a non-production copy. Do not treat a Git migration rollback as a database rollback.
- Reconcile every existing `store_orders.status='paid'` row and every `global_revenue_ledger` verified receipt against Paystack's authoritative transaction record. The migration deliberately aborts if either set is non-empty; do not delete, relabel, or silently grandfather rows to force it through.
- Confirm the live signing-secret feature is enabled in Paystack, record only the non-secret `whk_` key ID, and verify the exact live webhook URL. Never paste the `whsec_` value into chat, Git, CI logs or issue comments.
- Have an agreed maintenance window and named operator for monitoring webhook deliveries, payment/order reconciliation and provider retry events.

**Deployment sequence (must be rehearsed end-to-end before production):**
1. Freeze new checkout/order creation for the maintenance window; inventory in-flight payments and pending webhook deliveries.
2. Apply the migration once, only after its fail-closed guard is proven against the reconciled production snapshot. If it aborts, stop and investigate; do not weaken the guard.
3. Register the LIVE signing secret directly through the owner-authenticated `velora_register_paystack_webhook_secret` RPC. The secret is stored in Vault; the RPC returns metadata only. Confirm the registered key ID matches the provider's live header.
4. Deploy the current `paystack-webhook` immediately after the migration, then the corrected referral revenue and pinned-HTTPS source verifier functions. Keep outbound application/email/scheduler actions disabled.
5. Deliver a controlled, non-customer-impacting provider test event in a separate test-mode environment whose database and secret registry are isolated from production. Verify valid, invalid, stale, duplicate, rotation-overlap and mismatched-order cases; reconcile the resulting order/receipt state read-only.
6. Re-enable checkout only after the live webhook is returning successful acknowledgements and the provider dashboard plus database reconciliation agree. Confirm no fulfilment occurs without a matching signed, live-mode receipt.

**Rollback / forward-recovery rule:**
- Before the migration commits: abort the release and leave the current production handler/schema untouched; restore only a pre-release candidate deployment if one was introduced and proven not to be serving the configured live webhook URL.
- After the migration commits: do NOT roll back the SQL migration, remove the verifier role, restore shared `service_role` Vault access, regrant direct revenue/fulfilment writes, or redeploy the legacy webhook. Those actions would reopen the exact trust-boundary defect this migration closes.
- If the new webhook deployment or secret registration fails after commit, keep checkout paused, preserve the database guards, correct forward with a tested function/secret-registration patch, and use Paystack's documented retry/resend process plus authoritative transaction reconciliation. Paystack documents live retries over a 72-hour window when it does not receive HTTP 200; monitor this queue and do not manually write a paid status or receipt.
- A recovery drill is only passed when a failed delivery is retried with a fresh signature, duplicate delivery is idempotent, an already-paid order cannot be paid twice, and the legacy service-role path remains denied. The existing PG17 trust-boundary suite covers the core permission/signature/idempotency cases; a production rollback drill has NOT been run.

### Auth and advisor verification limitation — 2 January 2027

The latest project health check completed, but Supabase's security and performance advisor data sources were unavailable and direct database metadata queries timed out. The current connector exposes no read-only Auth configuration inspection action, so the previously observed **Leaked Password Protection Disabled** setting cannot be rechecked or changed in this pass. Treat that setting as unresolved: an owner must inspect Supabase Dashboard → Authentication → Security and enable leaked-password protection after confirming the supported Auth configuration, then recheck the security advisor. No Auth setting was changed.

### Free-plan recovery and authentication control constraints — 2 January 2027

A fresh project metadata check confirms the Supabase organisation is on the **Free** tier. Supabase's published plan matrix states that leaked-password protection is not included on Free, Point-in-Time Recovery is not included, and daily backups are a Pro feature. The security issue endpoint still reports `auth_leaked_password_protection` as a warning; the broader security/performance advisor checks remain unavailable. This is a known plan limitation, not a configuration change that can be solved by repeatedly retrying the Auth settings endpoint.

Consequences for release:
- Do not mark leaked-password protection as enabled or Auth security as fully verified. The feature requires a plan that includes it; no upgrade is authorised.
- Do not assume a provider-managed backup or PITR restore point exists. Before any production schema migration, establish and test an independent recoverable backup/export strategy that covers the database and the associated Vault/secret configuration. If that cannot be demonstrated, the migration remains blocked.
- Supabase's 1 January 2027 security advisory recommends reviewing account MFA, organisation membership/privileges, project passkeys, CAPTCHA, user MFA, Auth rate limits, email confirmation, RLS and network restrictions. These controls are not all exposed through the current read-only connector, so record them as **not verified**, not as passed.
- No paid plan change, Auth configuration change, credential rotation, or production setting change was made.
