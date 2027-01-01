# SECURITY DEFINER and Edge Function execution-path audit

**Audit date:** 2026-12-27  
**Project:** Supabase `gecptrxvdjwdtlktmmry` (read-only catalog/source inspection)  
**Repository workstream:** PR #129, `integration/recovered-framework-ddl-provenance-inventory`  
**Purpose:** establish privileged execution paths before proposing any production privilege revocation.

## Scope and limits

This is a read-only audit of PostgreSQL function metadata/definitions and deployed Edge Function inventory/source. No application rows were queried. No production DDL, DML, ACL, RLS, trigger, function, secret, Edge Function, scheduler, or project setting was changed.

The Supabase connector does not expose the Management API's project PostgREST configuration endpoint. The SQL setting `pgrst.db_schemas` returned NULL; this is not authoritative evidence of the exposed-schema list. Therefore, this report does not claim that all `public` functions are reachable through PostgREST.

## Database function inventory

The live catalog reports **45 SECURITY DEFINER functions** in the application schemas inspected:

| Schema | Count | EXECUTE by anon | EXECUTE by authenticated | EXECUTE by service_role |
|---|---:|---:|---:|---:|
| `private` | 4 | 0 | 1 | 3 |
| `public` | 41 | 0 | 10 | 27 |
| **Total** | **45** | **0** | **11** | **30** |

Role columns are overlapping privilege counts, not additive unique-function totals. The ACL expansion showed no explicit PUBLIC EXECUTE grants in this SECURITY DEFINER inventory. All functions are postgres-owned. Function settings and ACLs were read from `pg_proc`; this is a current-state snapshot.

### Authenticated-executable SECURITY DEFINER RPCs

The 11 functions with authenticated EXECUTE are:

| Function | Required caller-path review |
|---|---|
| `private.is_org_member(uuid,text[])` | Membership predicate helper; uses `auth.uid()` and optional role list. Review every caller for correct organization/row predicate. |
| `public.record_sector_source_run(...)` | Checks non-null `auth.uid()` and `private.is_org_member(p_organization_id)`; validates required identifiers, status/trigger values, non-negative counts and timestamps; writes a run row scoped to supplied organization. |
| `public.velora_claim_browser_application_tasks(text,integer)` | Browser worker claim path; verify caller identity, worker ownership and job/organization boundaries in function body and Edge Function. |
| `public.velora_claim_submission_tasks(text,integer)` | Submission worker claim path; verify user ownership and prevent unauthorized task acquisition. |
| `public.velora_get_preparation_queue_metrics(uuid)` | Metrics path; verify supplied organization is bound to caller membership and returned aggregates do not cross tenants. |
| `public.velora_heartbeat_browser_application_task(uuid,text)` | Heartbeat path; verify job is claimed by the supplied worker and that caller is authorized for that worker/job. |
| `public.velora_heartbeat_submission_task(uuid,text)` | Submission heartbeat path; verify claimed-job ownership and case/organization boundaries. |
| `public.velora_report_browser_application_task(uuid,text,jsonb,text)` | Browser result path; validate worker claim, outcome enum, report shape, evidence and allowed state transitions. |
| `public.velora_report_submission_task(uuid,text,text,jsonb)` | Submission result path; validate worker claim, result, evidence, and no false submitted/receipt state. |
| `public.velora_sync_submission_case_documents()` | Checks `auth.uid()`; updates only cases and source applications owned by that user. |
| `public.velora_sync_submission_cases()` | Checks `auth.uid()`; selects source application records by creator/user ID and upserts normalized cases. Review all source-table ownership and organization consistency. |

The worker claim/heartbeat/report RPCs are directly invoked by the authenticated browser/submission Edge Function paths. The sync RPCs are invoked by the submission queue Edge Function after validating the user's session. The source-run recorder is a member-authenticated write path. The membership helper is called from policies/functions and must not be treated as a general authorization decision without its caller's row/tenant predicates.

### Service-role-only privileged functions

The other 30 SECURITY DEFINER functions are not executable by anon or authenticated in the current catalog snapshot. They include queue claim/finish helpers, commerce sync queue operations, OAuth token storage/read/revocation, payment/commerce helpers, source verification/reconciliation, and scheduler operations. Their intended execution boundary is trusted server-side service-role code or database-owned trigger/event-trigger execution.

High-sensitivity examples:

- `velora_store_platform_oauth_tokens(...)`, `velora_read_platform_oauth_tokens(...)`, and `velora_revoke_platform_oauth_tokens(...)` are service-role-only. The store function checks that the supplied user is the workspace owner or an owner/admin member before writing Vault-backed token data. Edge Function callers must authenticate the actor and derive the user/org context from validated records, not trust arbitrary request fields.
- `velora_consume_submission_authorization(...)` is service-role-only. Its authorization consumption must be paired with the submission-case, organization, provider and route authorization checks in the calling server path.
- Queue claim/finish functions bind mutations to the stored worker ID and running job state. Worker IDs are not a substitute for authenticating the server caller; retain service-role-only EXECUTE.
- Source-verification and reconciliation functions write trust/status metadata. Confirm their callers only pass source records from the expected official-source verification path.

No function was granted to anon in this SECURITY DEFINER inventory. This is a positive control, not proof of safety for every service-role caller.

### Trigger and event-trigger functions

Catalog attachment checks identify:
- `public.add_organization_creator()`: attached to a table trigger; not an ordinary RPC route.
- `public.handle_new_auth_user()`: attached to an auth/user trigger; not an ordinary RPC route.
- `public.rls_auto_enable()`: attached as an event-trigger function; not an ordinary RPC route.

Their trigger/event-trigger invocation context and owner privileges must be reviewed separately from PostgREST EXECUTE reachability. Do not infer an API endpoint from a function's existence or its internal EXECUTE ACL.

## Edge Function inventory and execution boundary

The project inventory returned **72 Edge Functions**:
- 40 configured with gateway JWT verification enabled;
- 32 configured with gateway JWT verification disabled.

Gateway JWT verification disabled does not by itself mean unauthenticated execution: webhook and scheduled endpoints may authenticate with signed webhook payloads or scheduler secrets inside the handler. Conversely, gateway JWT enabled does not replace workspace/row authorization in the handler.

A source-level scan of the deployed function set found functions that use service-role/secret keys as well as functions using user-scoped clients. The following representative privileged paths were inspected in detail:

| Edge Function | Observed control / database path | Required follow-up |
|---|---|---|
| `velora-browser-agent-queue` | Calls `auth.getUser()`, then authenticated browser claim/heartbeat/report RPCs. | Confirm worker ID cannot be reused across users and every claimed task is bound to the authenticated owner/organization. |
| `velora-submission-agent-queue` | Calls `auth.getUser()`, syncs cases/documents and uses authenticated submission claim/heartbeat/report RPCs. | Confirm all state transitions, route permission and receipt evidence checks are enforced by the RPC and server workflow. |
| `velora-platform-connection` | Authenticates user, checks workspace owner/admin, then invokes service-role-only OAuth token RPCs. | Review provider allowlist, OAuth state/PKCE, redirect binding, scopes and organization/user binding end-to-end. |
| `velora-action-dispatcher` | Validates user and workspace owner; requires approved action; checks email policy; blocks portal submit when no executable adapter is registered. | Preserve explicit approval and disabled-email controls; verify every action type has a server-side authorization check. |
| `paystack-webhook` | Gateway JWT disabled; verifies Paystack HMAC-SHA512 signature and timestamp against raw body. | Verify idempotency, event-to-order binding and replay behavior against current Paystack contract. |
| `paystack-verify` | Authenticates user, loads only that user's order, calls Paystack transaction verification, checks live domain/status/reference/amount and updates the order. | Ensure ledger receipt creation is idempotent and only follows verified order state. |
| `velora-referral-revenue-engine` | Authenticates and restricts to workspace owner, then uses service-role writes to revenue ledger. | **Finding:** receipt input currently sets status `verified` from a supplied payment reference plus HTTPS evidence URL; it does not verify the payment with Paystack in that path. Treat such entries as unverified until independent payment reconciliation. |
| `velora-discovery-dispatcher` | Uses service-role client and scheduler secret or validated user path. | Trace every scheduled source invocation to source-rights preflight and per-source authorization. |
| `velora-opportunity-source-verifier` | Uses service-role client after user authentication in the inspected source. | Confirm it cannot elevate source provenance into current-open status without a fresh status check. |
| `velora-task-queue-control` | Uses service-role client and user authentication. | Verify each action is owner/admin scoped and cannot change another tenant's queue. |

The inventory is not a proof that every deployed handler is safe. The next pass must record all 72 function versions, JWT mode, authentication branch, client role, RPC/table/storage calls, and the exact database function dependencies in a machine-checkable matrix. In particular, inspect all 32 gateway-JWT-disabled handlers for an explicit webhook signature, scheduler secret, OAuth state or user-session guard appropriate to their role.

## Data API configuration: unresolved

The actual exposed-schema list and automatic-new-table-exposure setting remain unconfirmed. The repository `supabase/config.toml` does not contain the project-level Data API exposed-schema setting. The read-only SQL attempt `current_setting('pgrst.db_schemas', true)` returned NULL and must not be interpreted as the schema list.

Obtain the authoritative project PostgREST configuration through Supabase Management API:
`GET /v1/projects/{ref}/postgrest`
for project ref `gecptrxvdjwdtlktmmry`, using an authorized Management API token in a secure environment. Do not place the token in source control, chat, issue comments or logs. The current Supabase connector does not expose this endpoint. The Dashboard Data API settings are an alternative authoritative inspection surface.

Record the exact exposed schema array and automatic exposure toggle with timestamp and reviewer. Until then, PostgREST RPC reachability remains an open question.

## Revocation design gate

Do not write or apply a production privilege-revocation migration based only on this inventory. Before proposing one:

1. Confirm the authoritative exposed-schema configuration.
2. Complete the 72-function matrix and trace every database call to a function/table and authentication/authorization branch.
3. Inspect every SECURITY DEFINER definition and every indirect caller, including argument validation, tenant/owner checks, search path, dynamic SQL, and state-transition controls.
4. Verify the 11 authenticated-executable RPCs individually, including cross-user and cross-organization negative tests.
5. Preserve service-role-only execution for trusted workers, webhook/reconciliation and Vault operations; test that no user-facing route depends on broad service-role behavior.
6. Reconcile all 68 anon and 87 authenticated table-level non-RLS privilege grants with actual API exposure, application dependencies and ACL provenance.
7. Implement isolated PostgreSQL 17 tests and obtain independent security review before any production change.

**Disposition:** security and release gates remain open. This report is a read-only inventory and review plan, not a production security certification. No production privilege changes, migration, Edge Function deployment, source activation, merge or release occurred.


## Deeper review of authenticated queue RPCs (2026-12-27)

A follow-up read-only inspection fetched the complete definitions of the authenticated claim, heartbeat and report functions, and the deployed `velora-submission-agent-queue` source.

### Confirmed cross-member heartbeat authorization gap

The live `public.automation_jobs` RLS policy grants authenticated SELECT to any member of the row's organization (`private.is_org_member(organization_id)`). The authenticated role has SELECT and INSERT, but not UPDATE or DELETE, on this table.

Both `velora_heartbeat_browser_application_task(uuid,text)` and `velora_heartbeat_submission_task(uuid,text)`:
- require non-null `auth.uid()`;
- require the matching job ID, task family, running state and supplied `locked_by = p_worker_id`;
- require the caller to be a member of the job's organization;
- update `locked_at` without checking the job's recorded `output.claimed_by_user` against `auth.uid()`, or binding the worker ID to the authenticated user.

Because organization members can SELECT the row, they can potentially learn its job ID and `locked_by` value. A different member of the same organization could therefore refresh another member's lease. The report functions add a further ownership check against `job_applications.created_by` or `velora_submission_cases.created_by`, so this inspection did not establish that the second member can report/complete the other user's task. The demonstrated concern is cross-member lease interference/denial of service, not unauthorized application submission.

**Disposition:** confirmed authorization gap in the heartbeat predicates; exploitability depends on the actual exposed-schema/API route and the production worker behavior. Add negative tests using two users in the same organization: user B must not heartbeat user A's task even when B knows the job ID and worker ID. The safe code design is to bind the heartbeat to the authenticated claimant (for example, compare a trusted claim-owner field to `auth.uid()`) and retain worker/job lease checks. Do not patch production during this audit.

### Submission approval flag mismatch — not an external-submit bypass finding

The live `velora_claim_submission_tasks(text,integer)` definition inserts `automation_jobs` rows with `requires_human_approval=true`, but its candidate query does not test `approved_at` or the `requires_human_approval` condition before claiming them. This is an approval-state consistency gap that needs an explicit product decision and regression test.

The deployed `velora-submission-agent-queue` source currently returns a package with `autoSubmitAllowed:false` and `routeMode:"fill_and_review"`, and explicitly says no submission has been made. The report RPC records `filled_waiting_review`, `human_checkpoint`, `submission_unknown`, or `receipt_detected`; it does not mark an application as submitted. Therefore this query omission is **not evidence that the current Edge Function performs an unauthorized external submission**. Nevertheless, claim eligibility should honor the job approval contract or the job metadata should be corrected to represent the intended fill-only workflow. No production behavior was changed.

### Receipt evidence is not independent verification

Both report functions accept `receipt_detected` when the caller supplies a non-empty confirmation reference or an HTTPS confirmation URL. The RPC stores that information and sets an internal `receipt_detected` state; it does not independently verify the external portal receipt. Downstream reporting must not equate this state with a provider-confirmed submission or collected revenue. Keep it as unverified evidence until a separate trusted verification process confirms it.

### Browser submission task constraints

The browser claim RPC requires a signed-in user, an enabled/online application profile, a member organization, a user-owned application, a verified route, and a linked CV. It caps the claim batch at three and excludes already uncertain/submitting execution states. It seeds `submission_allowed=false`. The corresponding report RPC requires the application to be owned by the caller and treats `submission_unknown` as non-retryable. These are positive controls; they do not remove the heartbeat gap above.



## Isolated heartbeat regression fixture

Added `supabase/tests/security_definer_heartbeat_ownership_test.sql` and workflow `.github/workflows/security-definer-heartbeat-ownership-contract.yml` on this branch. The fixture creates disposable roles, minimal organization/job tables, a test `auth.uid()` implementation and two SECURITY DEFINER heartbeat predicates inside a transaction. It asserts that:
- a second member of the same organization can read the first member's worker ID under the member SELECT policy;
- the current production predicate's authorization shape accepts that second member's heartbeat;
- a claimant-bound predicate rejects the second member and accepts the actual claimant.

This is an isolated contract fixture that reproduces the observed predicate shape. It is not a test against production DDL or the live Supabase project, and it does not prove a production exploit. The environment used for this audit has no local PostgreSQL client or Docker runtime, so the fixture has **not** been executed locally. The GitHub Actions workflow was added to run it on PostgreSQL 17; no workflow run has yet been observed for the latest commit.



## CI result and deployed-handler spot checks (2026-12-27)

### Isolated PostgreSQL 17 fixture results

The latest branch head `fe561f09edfbbc36c1ca3d8e9f5aacf66f5864f2` now has successful GitHub Actions runs for both isolated PostgreSQL 17 fixtures:

- Public table default-ACL contract: run `52146661919`, job `PostgreSQL 17 default-ACL semantics (isolated fixture)`, conclusion **success**.
- SECURITY DEFINER heartbeat ownership contract: run `52146661913`, job `PostgreSQL 17 isolated heartbeat ownership fixture`, conclusion **success**.

Both jobs completed their PostgreSQL service initialization and their respective `psql -v ON_ERROR_STOP=1` fixture step. This supersedes the earlier statement that no workflow run had been observed. These are fixture-only CI results; they do not validate production DDL, production PostgREST reachability, live Supabase behavior, or a deployed fix.

### Additional deployed source observations

The current deployed Edge Function versions were re-fetched read-only. The following observations refine, but do not replace, the broader 72-function inventory:

| Function (deployed version) | Gateway JWT | Observed handler control | Disposition |
|---|---:|---|---|
| `paystack-webhook` v18 | off | Verifies the raw request body with Paystack HMAC-SHA512; enforces a five-minute timestamp window for the timestamped signature; calls Paystack transaction verification and reconciles against the stored order before ledger upsert. | Positive controls observed. Keep webhook signature, order binding, idempotency and live/test-domain checks in regression coverage. |
| `velora-referral-revenue-engine` v2 | off | Calls `auth.getUser()`, restricts the actor to the configured owner, and confirms organization ownership. Its receipt-write branch accepts a non-empty payment reference plus HTTPS evidence URL, then assigns `status='verified'` and `verified_at` without a Paystack transaction verification call in that branch. | Confirmed revenue-integrity gap remains. An owner-authenticated write is not independent payment verification. Do not count these entries as collected revenue until reconciled against Paystack or another authoritative payment provider. |
| `velora-platform-connection` v2 | off | Authenticates a bearer session inside the handler; checks organization owner/admin; uses one-time hashed OAuth state, expiry, PKCE, configured provider settings, required scopes, identity endpoint, and service-role-only token RPCs. | Positive controls observed in the inspected path. Complete provider configuration/redirect and per-action authorization review before relying on it for any provider. |
| `velora-email-auto-sender` v22 | off | Wrapped with the `velora_scheduler` secret; checks owner/org and communication policy; skips when email or auto-send is disabled or approval is required; rejects actions requiring human approval; uses compare-and-set queue claiming; records uncertain sends without automatic retry. | No sending authorization established by this inspection. The deployed policy remains the controlling gate; retain disabled state until separate legal/operational approval. |
| `velora-google-oauth-callback` v10 | off | Validates one-time hashed OAuth state and expiry, atomically consumes it, checks PKCE verifier, validates configured Google account identity and required scopes, encrypts refresh token before storage. | Positive controls observed. Review state-creation tenant/actor binding and token-row uniqueness/RLS separately. |
| `commerce-connection-start` v7 | off | Requires bearer user session, fixed allowed Origin, Shopify-only provider, validated shop domain, owner/admin membership, one-time state with expiry, and checks a server-side callback-ready flag before starting OAuth. | Authorization intentionally fails closed while callback-ready is false. Verify callback HMAC/state consumption and Vault storage before enabling. |
| `velora-scheduled-worldbank-discovery` v17 | off | Uses the `velora_scheduler` secret wrapper, checks source registry permission before publisher access, records a source run, and leaves eligibility/current-open status unverified. | Positive source-rights/status controls observed in this importer. |
| `velora-scheduled-ted-discovery` v14 | off | Uses the `velora_scheduler` secret wrapper, checks source registry permission before publisher access, persists cursor state, and leaves eligibility unverified. | Positive source-rights/status controls observed in this importer. |

This is a bounded spot check of eight deployed handlers, not the completed machine-checkable matrix of all 32 gateway-JWT-disabled handlers. No Edge Function source was modified or deployed.

### Current release blockers

1. The actual project Data API exposed-schema array and automatic-new-table-exposure toggle remain unknown; `current_setting('pgrst.db_schemas', true)` returning NULL is not authoritative.
2. The cross-member heartbeat gap remains an observed production predicate weakness, but reachability still depends on the unconfirmed PostgREST/API surface and worker behavior.
3. The referral revenue engine can mark a receipt verified without independently verifying payment. Existing ledger rows created through that path must not be treated as verified cash receipts without reconciliation.
4. The full 72-function call/dependency matrix and independent security review remain incomplete.
5. The two Vercel deployment checks are still blocked by the free-tier daily deployment quota; no paid upgrade is authorized or proposed.

No production ACL, RLS policy, function, trigger, row, secret, scheduler, Edge Function, migration, source activation, external submission, merge or deployment was changed by this follow-up.



## Additional scheduled Edge Function source review (2026-12-27)

Four additional deployed handlers were fetched read-only. All four use the `withSupabase({ auth: "secret:velora_scheduler" }, ...)` wrapper and reject non-POST requests. This is a handler-level scheduler-secret boundary; gateway JWT is disabled for these functions, so the wrapper's secret validation and rotation remain security-critical.

| Function (deployed version) | Observed behavior | Finding / required follow-up |
|---|---|---|
| `velora-source-registry-health-check` v8 | Selects disabled, `not_tested` sources for the fixed organization; probes HTTPS URLs; records health metadata only; never enables a source. Credentialed/licensed modes are skipped. | **Policy ambiguity:** the code explicitly includes `access_mode = 'manual'` in the automated probe set and sends HEAD or a one-byte Range request. A manual-only classification should not be treated as permission for automated network access without an explicit rights rule. Confirm that this limited probe is permitted for each affected source; otherwise exclude manual mode. The hostname check blocks literal private IPv4 and local names but does not resolve hostnames to reject DNS answers in private/reserved ranges. |
| `velora-route-finder` v2 | Reads up to three draft proposals, loads each source URL, fetches HTML/text, extracts an email near application instructions, and updates the proposal route metadata. It sends nothing. | **SSRF hardening required:** URL validation checks HTTPS and a limited set of literal/private host forms, but does not resolve hostnames to reject private/reserved DNS answers; it follows redirects automatically without revalidating each redirect destination. Treat source URLs as untrusted. Require per-hop redirect validation and public-address enforcement (ideally pin the validated destination) before this server-side fetch is relied on. The resulting `route_verified=true` is based on text heuristics, not an independently validated submission endpoint; label it as a candidate route until stronger validation exists. |
| `velora-proposal-generator` v4 | Scheduler-only service-role worker; claims a candidate, loads its opportunity, calls Gemini, and saves a draft. Prompt explicitly treats listing text as untrusted, prohibits invented credentials/prices/guarantees, and says not to browse/send/sign. | Positive draft-only controls observed. The route is left unverified. Confirm database claim uniqueness/idempotency and ensure generated content remains a draft until the platform's authorized submission workflow independently validates route, eligibility, user authorization and required declarations. |
| `velora-global-source-connector-engine` v5 | Scheduler-only worker; selects intake rows in `approved_for_testing`; checks rights status, automation flag, auth requirement and permitted action; supports configured RSS/JSON; rejects redirects and non-HTTPS; caps body at 1 MB; deduplicates by organization/source URL; records imported rows with eligibility and current status unverified. | Positive rights/status gates observed. **DNS rebinding hardening required:** it resolves A/AAAA records and rejects private/reserved answers, but then calls `fetch` by hostname rather than pinning the validated address. A DNS answer could change between validation and connection. Validate/pin the actual connection destination or use a hardened egress proxy. Also verify all configured field mappings and source-specific reuse rights before activation. |

### Scope and disposition

These are source-code observations from the deployed versions returned by Supabase on 2026-12-27; they are not runtime penetration tests. The scheduler-secret wrapper is a positive control but does not remove server-side request forgery, DNS rebinding, or source-rights concerns inside the handler.

The four functions above are additional to the eight previously documented handler spot checks. The 32-function gateway-JWT-disabled inventory is still not fully reviewed, and no claim is made that these 12 spot checks constitute a complete Edge Function audit.

**Required next steps:** independently review the SSRF and manual-access findings; add isolated tests for blocked private/reserved DNS answers, redirect-to-private targets, DNS rebinding/connection pinning, and manual-only sources; then review the remaining disabled-JWT handlers. Do not deploy a fix or enable sources as part of this documentation-only change.

No production function, source configuration, scheduler, row, secret, ACL, RLS policy, migration or deployment was changed.



## Additional gateway-JWT-disabled handler review (2026-12-27)

Five more deployed handlers were fetched read-only. Their deployed versions and observed control paths are recorded below. These are source inspections, not runtime penetration tests.

| Function (deployed version) | Authentication / privileged path | Observed behavior and disposition |
|---|---|---|
| `velora-task-worker` v37 | Does not use the shared `withSupabase` wrapper. It accepts a scheduler credential from the `apikey` header only for the configured workspace; otherwise it requires a Bearer session validated with `auth.getUser()` and checks workspace owner/admin membership before creating a service-role client. | Positive authentication and tenant-role checks observed in the inspected entry path. CORS Origin validation is not treated as authentication. The worker claims a maximum of two jobs and writes task artifacts/results through service-role access. The inspected completion payload explicitly marks output draft-only and says no external submission, client contact, repository write, deployment, payment or signature occurred. Independently verify the database worker RPC ownership predicates and scheduler-secret rotation; this source check does not prove them. |
| `velora-email-reply-monitor` v6 | Uses `withSupabase({ auth: "secret:velora_scheduler" }, ...)`; fixed organization and sender constants; accesses the admin client only inside the scheduler-wrapped handler. | Inspected code reconciles sent/uncertain messages, reads Gmail metadata and records inbound events/opt-outs. Refresh tokens are decrypted server-side and rotated tokens re-encrypted before storage. No outbound-send operation was found in the reviewed handler. Verify the wrapper's secret handling and database-side organization/recipient constraints independently. |
| `velora-scheduled-application-preparer` v16 | Uses the scheduler-secret wrapper and a preparation pause flag; service-role database/storage operations occur inside the wrapped handler. | Reads application, document and opportunity records; downloads private application documents; calls configured AI providers and writes preparation drafts/queue outcomes. It does not submit applications in the inspected path. Keep preparation disabled/paused until provider-cost, document-data handling, queue-claim ownership and truthful-output controls are independently validated. |
| `velora-grantsgov-detail-enrichment` v14 | Uses the scheduler-secret wrapper; fixed organization and fixed official Grants.gov detail endpoint. | Writes source-detail evidence and run-ledger results. The output explicitly keeps `source_verified=false` and eligibility unassessed; it does not submit applications. Positive fixed-endpoint and non-promotion controls observed. Review source registry rights and the exact wrapper configuration before relying on scheduled invocation. |
| `velora-grantsgov-status-reconciler` v6 | Uses the scheduler-secret wrapper; fixed organization and fixed official Grants.gov search endpoint. | Defaults to dry-run (`dry_run !== false`); only persists status evidence when explicitly invoked with `dry_run: false`. Writes are organization-scoped and conditional on the record remaining unverified. Positive dry-run and scope controls observed; independently test exact-ID matching and status classification before treating results as current-open verification. |

### Updated coverage and disposition

The documented spot checks now cover 17 of the 32 deployed functions with gateway JWT verification disabled. This is not a complete handler audit or a runtime reachability assessment. The remaining 15 handlers still require review, including their secret/wrapper configuration, service-role use, external fetch destinations, user/session authorization, tenant scoping, and any outbound side effects.

The latest PR commit's two isolated PostgreSQL workflows passed: SECURITY DEFINER heartbeat ownership contract and public-table privilege default-ACL contract. Those tests do not validate Edge Function authentication, network egress, or live PostgREST reachability. No submitted independent review or inline review thread was present at the last PR review-state check.

No production function, source configuration, scheduler, row, secret, ACL, RLS policy, migration, external submission, merge or deployment was changed by this review.


## Five further gateway-JWT-disabled discovery/importer reviews (2026-12-27)

Five deployed handlers were fetched read-only. All use the scheduler-secret wrapper. The observations below concern the returned deployed versions, not repository proposals or future PR code.

| Function (deployed version) | Observed behavior | Security / release disposition |
|---|---|---|
| `velora-scheduled-ustda-discovery` v8 | The handler returns an unconditional `paused: true` response immediately after the POST check. The later feed-fetch and import implementation is unreachable in this deployed version. | **Positive current stop control:** no USTDA feed fetch or database write occurs through this handler path. Do not infer that its dormant import code has passed rights review; keep paused until commercial reuse and bidder-eligibility review is completed. |
| `velora-canadabuys-csv-connector` v5 | Fixed CanadaBuys CSV URL; manual redirect handling blocks 3xx responses; 10 MB response cap; default dry-run; `commit: true` causes import and updates the fixed global-source-intake row. | **Source-rights preflight gap in deployed code:** before the `commit` branch, the handler does not read or validate the intake row's current permission/rights decision, approved field scope, or source authorization. A scheduler-secret caller can set `commit: true` and reach the import path. This is a high-priority finding; reconcile against the newer PR #123/#124 source-rights work and do not treat the deployed v5 handler as covered by repository-only tests. The source URL is fixed and redirects are blocked, so no arbitrary URL SSRF was observed in this handler. |
| `velora-grantsgov-eligibility-retry` v1 | Fixed Grants.gov detail endpoint; defaults to dry-run; verifies exact source ID, opportunity number and normalized title; saves official eligibility text only when explicitly invoked with `dry_run: false`. | Positive identity-match and non-promotion controls: saved records retain `eligibility_status: "unassessed"` and explicitly state that foreign applicant eligibility is not inferred. Test the queue RPC's tenant scope and exact identity matching independently. |
| `velora-nigeria-open-contracting-discovery` v12 | Fixed Taraba OCDS and Kaduna KADPPA/CoST OC4IDS endpoints; fetches records, writes opportunities and upserts registry rows with `enabled: true`. | **Source-rights preflight gap:** this handler does not check an existing source-rights/permission decision before publisher requests or before enabling/upserting registry entries. It hardcodes licence descriptions/terms URLs. Confirm source-specific reuse rights, exact permitted fields and current authorization before activation; do not equate a public endpoint or a licence URL with completed rights approval. The endpoints are hardcoded, not caller-supplied. |
| `velora-uk-procurement-discovery` v2 | Fixed UK Find a Tender and Contracts Finder endpoints; pagination accepts only HTTPS links on the two named hosts; upserts registry rows as enabled/open-data and imports notices with current status and bidder eligibility unverified. | Positive pagination-host and non-submission controls. **Source-rights governance gap:** the handler itself writes `rights_status: "open_data"` and enables each source without consulting a separately approved source-rights decision. Validate the OGL terms, source-specific reuse scope and field permissions through the source-rights workflow before relying on this as an authorization gate. Pagination is host-allowlisted, though DNS destination pinning is not demonstrated by this source inspection. |

### Updated coverage and next controls

Documented source inspection now covers 22 of the 32 deployed gateway-JWT-disabled functions; ten remain. This is not a complete security audit, and source inspection alone does not prove network reachability or wrapper configuration.

Priority follow-up is to reconcile the deployed CanadaBuys v5 source-rights gap against the newer repository PR chain and ensure no production scheduler can invoke the older path without an effective permission preflight. Also review the Nigeria and UK registry self-enablement behavior against the authoritative source-rights workflow. Do not activate sources, deploy code, or alter production configuration as part of this audit.

The USTDA handler is currently fail-closed by an unconditional pause. The Grants.gov eligibility retry remains dry-run by default and does not promote eligibility. These positive controls do not offset the separate source-rights findings.

No production function, source configuration, scheduler, row, secret, ACL, RLS policy, migration, external submission, merge or deployment was changed by this review.


## Five additional gateway-JWT-disabled discovery/reconciliation reviews (2026-12-27)

Five more deployed handlers were fetched read-only. All scheduler handlers below use the `velora_scheduler` secret wrapper. The freelance importer instead validates a user Bearer session and uses the user's Supabase client.

| Function (deployed version) | Observed behavior | Security / release disposition |
|---|---|---|
| `velora-scheduled-remote-work-discovery` v24 | Scheduler wrapper; checks exact Jobicy and Himalayas registry rows for `enabled=true`, `rights_status="open_data"` and `health_status="healthy"` before fetching. Remote OK is explicitly held pending clearer commercial-reuse permission; other unapproved feeds are not fetched. | Positive source-rights gating and no-reenable behavior observed. It preserves source links and marks country eligibility/current status unverified. Continue checking freshness and the actual terms supporting each registry decision. |
| `velora-scheduled-grantsgov-discovery` v9 | Scheduler wrapper; fixed official Grants.gov API; upserts the source registry as enabled before fetching, then imports posted/forecasted notices. | **Source-rights workflow bypass:** the handler itself sets `enabled=true` and does not read a prior approved rights decision or permitted-field scope. Public availability and a terms URL are not a substitute for the source-rights authorization record. Reconcile with the source-rights PR chain; do not use this handler's self-created registry state as proof of approval. Applicant eligibility remains unassessed in the inspected path. |
| `velora-south-africa-etenders-discovery` v2 | Scheduler wrapper; fixed South African eTenders OCDS API; fetches paginated releases and upserts registry state with `enabled=true` and `rights_status="open_data"`. | **Source-rights workflow bypass:** the importer asserts open-data status and enables the source itself without checking a separately approved rights decision or field scope. Verify current terms and the exact permitted data fields through the authoritative source-rights process before relying on automated ingestion. Source records remain unverified and eligibility unknown. |
| `velora-canadabuys-official-reconcile` v2 | Scheduler wrapper; fixed CSV endpoint; blocks redirects, caps response at 20 MB, defaults to dry-run, and on `commit: true` invokes `velora_reconcile_canadabuys_records` for existing rows matched by source reference and normalized title. | Positive fixed-endpoint, redirect-blocking, dry-run and identity-match controls. **Authorization gap:** no current source-intake permission/rights/field-scope check is visible before the fetch or commit RPC. The RPC may protect row-level reconciliation but does not replace an explicit source-rights preflight. Reconcile this deployed v2 path with the CanadaBuys source-rights PR work. Reconciliation does not verify bidder eligibility or authorize submission. |
| `velora-freelance-opportunity-import` v19 | Does not use the scheduler secret. Requires an allowed Origin and a valid Bearer session via `auth.getUser()`; reads the user's memberships; uses that user-scoped client to read registry rows and write opportunities. Fetches only exact Jobicy/Himalayas entries marked enabled, healthy and open-data. | Positive user-session and registry-gating controls; no service-role client was observed. It chooses a named Velora workspace if present, otherwise the first membership, and does not require owner/admin role for the import. Verify that the user-scoped RLS policies and workspace-selection behavior intentionally permit any member to create these source records; do not assume Origin validation is an authorization control. Records remain unverified and no applications are submitted. |

### Updated coverage and disposition

The documented spot checks now cover 27 of the 32 deployed gateway-JWT-disabled handlers. Five remain. This is still a bounded source review, not a complete security audit or proof of gateway/network reachability.

The source-rights gaps now identified across deployed CanadaBuys v5/v2, Grants.gov v9, South Africa eTenders v2, Nigeria OCDS v12 and UK procurement v2 should be reconciled with the current repository PR dependency chain. Ensure scheduler invocation cannot self-approve a source by writing `enabled` or `rights_status` fields. Keep source activation blocked until the independent source-rights review resolves these discrepancies.

No production function, source configuration, scheduler, row, secret, ACL, RLS policy, migration, external submission, merge or deployment was changed by this review.


## Final five gateway-JWT-disabled handler reviews (2026-12-27)

The remaining five deployed handlers were fetched read-only. This completes source-code spot inspection of all 32 functions returned by the project's Edge Function inventory with `verify_jwt=false`; it does not complete the wider RPC, PostgREST, runtime or independent security audit.

| Function (deployed version) | Observed behavior | Security / release disposition |
|---|---|---|
| `velora-sector-opportunity-source-verifier` v22 | Scheduler-secret wrapper; fixed organization; HTTPS-only URLs; source-name-to-host allowlist; manual redirect handling; 256 KiB response cap and 12-second timeout; title-content matching; updates only rows still `source_verified=false`. Its own definition explicitly says this proves neither current-open status nor deadline, eligibility or commercial legitimacy. | Positive host allowlist, redirect blocking, bounded fetch and narrow verification semantics. **Remaining gaps:** no source-registry enabled/rights-status preflight is visible before the fetch; a source can be probed based on source-name/domain mapping even if its registry permission has since been withdrawn. DNS answers are not pinned/rejected against private/reserved ranges, so approved-host DNS rebinding remains a hardening requirement. |
| `velora-scheduled-freetender-discovery` v6 | Scheduler-secret wrapper; fixed FreeTender JSON Feed endpoint; imports up to 200 records; labels FreeTender as an aggregator, retains attribution/original links and leaves source verification and eligibility false/unknown. It upserts its own registry row with `enabled=true`. | **Source-rights self-approval gap:** no prior approved rights decision or permitted-field scope is checked before fetch/import; the importer itself enables the registry row. FreeTender is an aggregator, so each notice must retain issuer provenance and reuse rights must be established separately. |
| `scheduled-opportunity-discovery` v11 | Scheduler-secret wrapper; fetches Remote OK, Jobicy, Arbeitnow, Himalayas and We Work Remotely feeds; writes into the legacy `public.opportunities` table via service-role access. It preserves location/eligibility caveats and does not submit applications. | **Legacy source-rights bypass:** this handler fetches all five feeds without checking the current source registry's enabled/rights/health state. This conflicts with the newer remote-work importer, which gates Jobicy/Himalayas and holds Remote OK pending clearer reuse permission. Treat this deployed legacy path as an unresolved bypass; reconcile scheduler invocation and legacy-table writes against the source-rights PR chain. |
| `velora-afdb-corporate-solicitations-import` v6 | Scheduler-secret wrapper; fixed AfDB corporate-solicitations RSS endpoint; creates/updates registry initially disabled, fetches and filters solicitations/EOIs, writes opportunities, then enables the registry after a successful fetch. | **Source-rights self-approval gap:** no independent rights approval or field-scope check is visible before fetch/import; successful HTTP/RSS retrieval is used to enable the source. The feed's terms/reuse rights must be approved independently. Imported notices remain source-unverified and eligibility-unknown. |
| `velora-afdb-procurement-import` v7 | Scheduler-secret wrapper; fixed AfDB project-procurement RSS endpoint; initially writes a disabled registry row, fetches feed data, filters notice types and AfDB-hosted item URLs, then enables the registry after a successful import. | **Source-rights self-approval gap:** same pattern as the corporate importer; successful fetch enables the registry without a prior rights/field-scope decision. Host validation for item URLs uses an `endsWith("afdb.org")` check, which also accepts deceptive hostnames such as `not-afdb.org`; tighten to exact `afdb.org` or a dot-delimited subdomain match before trusting stored notice links. Source verification and bidder eligibility remain false/unknown. |

### Complete 32-handler inventory disposition

The deployed inventory returned 32 Edge Functions with gateway JWT verification disabled. All 32 now have a bounded source-code inspection recorded in this audit document. This is not equivalent to a completed security certification: it does not establish whether the Data API exposes each RPC, whether scheduler secrets are rotated/stored correctly, whether all service-role RPC predicates are safe, or whether external DNS/network behavior can be exploited at runtime.

Cross-cutting issues requiring resolution before production release:

1. **Source-rights enforcement is inconsistent.** Several older/deployed importers self-set `enabled=true` or `rights_status="open_data"`, or fetch without checking registry permission. The newer source-rights preflight PR work must be reconciled with deployed function versions and actual scheduler invocations. A registry row created or enabled by the importer itself is not an independent authorization decision.
2. **Legacy duplicate path:** `scheduled-opportunity-discovery` v11 still imports remote-work sources into legacy `public.opportunities` without checking the current source-rights registry. Confirm it is disabled/not scheduled or replace it with the gated importer through an approved change.
3. **Server-side fetch hardening:** `velora-route-finder`, `velora-global-source-connector-engine` and the source verifier have previously documented redirect/DNS-rebinding concerns. Validate actual connection destinations and block private/reserved addresses; a hostname allowlist alone is not sufficient.
4. **External action safety:** inspected worker/preparer/proposal/email paths are draft/reconciliation oriented; no evidence from this source review authorizes external submissions, outreach, signatures, payments or deployments.
5. **Independent review remains mandatory.** The PR still requires independent security review, the actual Data API exposed-schema configuration, full privileged RPC caller/tenant review, and the production-vs-repository schema/migration provenance reconciliation.

No production function, source configuration, scheduler, row, secret, ACL, RLS policy, migration, external submission, merge or deployment was changed by this review.


## Reconciliation against the existing source-rights PR chain (2026-12-27)

A read-only comparison of the deployed function inventory, production `cron.job` rows, and current PR heads maps the previously identified source-rights gaps to existing repository work. **These are code-level repairs only until their PRs are independently reviewed, merged in dependency order, and deliberately deployed.** The live deployed handlers and schedules have not been changed.

| Deployed path / finding | Existing repository coverage | Production scheduler evidence (read-only) | Remaining disposition |
|---|---|---|---|
| Grants.gov discovery, TED discovery, USTDA discovery, AfDB project procurement, AfDB corporate solicitations, Grants.gov detail enrichment; old handlers self-enable or lack rights preflight | PR **#119** adds exact read-only source-rights preflight to all six, removes importer self-activation/health writes, and adds health-check restrictions plus PostgreSQL/static contracts. Exact head `d9cf9c3`; validation run `52127967303` passed. | Active cron jobs: #2 TED, #9 Grants.gov discovery, #10 Grants.gov detail enrichment. No matching AfDB or USTDA cron command was found in the inspected `cron.job` rows. | Keep #119 unmerged pending independent security and 86-row reset-impact review. Deployed functions remain old until a separately approved deployment. AfDB/USTDA code paths still need exact invocation/configuration confirmation if scheduled elsewhere. |
| FreeTender, Nigeria OCDS/Kaduna, South Africa eTenders, CanadaBuys CSV, sector opportunity verifier | PR **#124** is the current follow-on based on PR #119's exact head. It restores/gates these five paths; CanadaBuys also checks the separate intake authorization; it adds source-intake tests and production scheduler mapping. Exact head `22a836c`; validation run `52133971080` passed all five jobs. | Active cron jobs: #12 FreeTender, #13 Nigeria, #14 verifier, #35 CanadaBuys CSV, #36 South Africa eTenders. Job #33 CanadaBuys official reconciliation is inactive. | PR #124 remains draft pending independent security review and reconciliation of the CanadaBuys stale free-text review note. Do not deploy before PR #119's base and the full stacked review gate are resolved. |
| Generic RSS/JSON source connector engine | PR **#124** restores it and adds exact source-registry preflight plus both required intake actions; removes intake status/connector-state promotion. | Active cron job #29 invokes the generic connector engine every 15 minutes. | High priority: deployed v5 is active until a separately approved deployment of the gated implementation. |
| Remote-work feeds and World Bank discovery; exact source allowlist, registry preflight, and freelance workspace fallback | PR **#90** gates scheduled remote-work and World Bank sources, restores the deployed remote-work v24 implementation into Git, and removes arbitrary first-membership fallback from freelance discovery. Exact head `8dfa467`; validation run `51914955414` passed. | Active cron jobs: #5 remote-work discovery and #11 World Bank discovery. | PR #90 is draft and still requires independent review/staging. The deployed handlers remain unchanged. |
| Legacy `scheduled-opportunity-discovery` v11 remote-feed importer | No active `cron.job` command targeting this function was found in the inspected production cron inventory. The active scheduled remote-work path is `velora-scheduled-remote-work-discovery` v24, covered by PR #90. | No matching cron job found. | Do not assume the legacy function is scheduled or active from its existence alone. Keep it out of any scheduler mapping unless another invocation mechanism is discovered; separately search application/manual callers before decommissioning it. |
| Source-registry health checker | PR #119 restricts health probes to disabled, reviewed public-no-key sources with non-empty permitted field scope; manual-only sources are not probed. | No matching cron job found in the inspected cron inventory. | Confirm any manual/other invocation mechanism and exact deployed version before relying on the new gate. |

### Dependency and overlap warning

- PR #119 head is `d9cf9c3edc9049a59459e1db0107763cbd15087c`.
- PR #124 explicitly targets PR #119's exact head and is the current stacked follow-on for the five restored scheduled paths and generic connector.
- PR #123 is an older overlapping follow-on whose base SHA is `1bee67b206ea0ed07c8ae666acf57fdb72dc0855`, not PR #119's current head. It duplicates the same five restored scheduled paths now represented in PR #124. Do not merge #123 independently or use it as the current dependency base; reconcile/close or retarget it only through an authorized maintainer decision after reviewing its unique commits.
- PR #90 targets `main` independently and covers remote-work/World Bank behavior. Preserve it as a separate review unit unless an explicit conflict/dependency is identified.
- PR #119, #123, #124 and #90 each have passing source-validation runs on their recorded heads. Passing CI does not constitute independent security review, production deployment, or proof of runtime behavior.
- The latest PR #129 commit `752eb2d` now also has both isolated PostgreSQL workflows passing: heartbeat ownership contract run `52149724529` and public-table default-ACL contract run `52149724568`.

### Immediate safe sequence

1. Obtain independent security review of PR #119's source-rights RPC, migration/reset impact, permitted-field semantics and six importer call sites.
2. Resolve PR #123's stale overlapping base/duplicate scope without merging it independently.
3. Review PR #124 against PR #119's exact current head, including the active job #29 generic engine and the CanadaBuys structured-vs-free-text authorization discrepancy.
4. Review PR #90's exact remote-feed allowlist, World Bank gate and freelance workspace membership behavior.
5. After review and ordered merges, perform staged deployment verification of each active scheduled path before any production deployment or source activation. Do not change cron schedules or deploy from this audit.

No production function, cron row, source configuration, row, secret, ACL, RLS policy, migration, external submission, merge or deployment was changed by this reconciliation.


## Live operational-impact measurement for PR #119 reset migration (read-only, 2026-12-27)

The production database was queried read-only to quantify the proposed `20261226210000_snapshot_and_reset_unproven_opportunity_verification.sql` effects. These counts are current catalog values at query time, not a simulation or migration execution.

### Source-registry effect

- Current `sector_source_registry` rows: **91**.
- Rows matching the migration's complete reset predicate: **86**.
- Currently enabled rows among those: **12**.
- Current rows with `rights_status` in `open_data / permission_granted / licensed`: **19**.
- Rows with non-empty `permitted_fields`: **20**.
- Rows using a non-manual access mode: **55**.
- Rows with health status other than `not_tested`: **83`.

The migration snapshots all 91 rows, then resets the 86 matching rows to disabled, manual access, empty permitted fields, `not_tested` health, and cleared coverage/check metadata; trusted-looking rights labels are changed to `unreviewed`. This is intentionally fail-closed but broad: it will disable 12 sources currently enabled, including sources whose schedules are active. The production cron inventory shows active jobs for TED, remote-work, Grants.gov discovery/detail, FreeTender, Nigeria OCDS, the sector verifier, the generic source connector, CanadaBuys CSV, and South Africa eTenders. These jobs will be blocked by the new exact-row rights preflight after the reset until their registry rows are independently reviewed and re-enabled with appropriate field scopes. The CanadaBuys official reconciliation cron job is currently inactive. An enabled manual-only NLNG source is also among the reset population; the reset would disable it even though its access mode is manual.

### Opportunity verification effect

- Current `sector_opportunities` rows: **63,873**.
- Rows matching the migration's snapshot/reset predicate: **62,544**.
- `source_verified=true`: **5,189**.
- `current_status_verification` values: 932 `verified_open`, 79 `verified_not_open`, 1 `verified`, and 62,861 `unverified`.
- All 932 `verified_open`, all 79 `verified_not_open`, and the single `verified` row have non-null `current_status_checked_at` timestamps.
- Of the 932 `verified_open` rows, 907 also have `source_verified=true` and 904 have eligibility status other than `unassessed`.
- Eligibility status is `unknown` on 62,465 rows, `unassessed` on 1,402 rows, `eligible_verified` on 4 rows, and `potential_match` on 2 rows. The reset will normalize the 62,465 `unknown` rows to `unassessed` as part of the same predicate.

The migration preserves prior values in an immutable legacy snapshot but resets all matching live flags. Snapshotting protects auditability; it does not preserve current operational semantics for consumers of the live table. The 932 timestamped `verified_open` records and 80 other timestamped verified-status records are a substantial release-impact cohort. Their writer provenance and evidence should be classified before deciding whether a blanket reset is necessary. The 62,465 `unknown` eligibility values are also a large normalization cohort and should be explicitly distinguished from genuinely asserted eligibility.

### Required pre-merge operational gate

1. Produce a row-level impact manifest (stable IDs, source, prior flags/statuses, timestamps, evidence references and intended disposition) for all 62,544 opportunity rows and all 86 source-registry rows. Keep it private; do not expose personal/application data.
2. Trace the writer and evidence provenance for the 932 `verified_open` and 80 other timestamped verified-status records. Split demonstrably supported records from records with no trustworthy evidence; do not assume timestamps alone establish provenance.
3. Confirm the 12 currently enabled sources and active scheduler jobs that will stop. Record expected outage/continuity behavior and the independent rights review needed to restore each one. Preserve manual-only sources as manual workflows rather than accidentally implying automated permission.
4. Decide whether the 62,465 `unknown` eligibility values should be normalized in this migration or handled separately from the trust reset.
5. Add regression/impact assertions against a production-shaped isolated fixture and obtain explicit operational approval for the quantified blast radius before merge or production SQL execution.

**Disposition:** PR #119's source-rights preflight can remain a fail-closed control, but the broad reset migration is not ready for merge/application based only on current tests. The quantified impact requires a separate operational decision and evidence-provenance review. No production rows, schedules, functions, migrations, secrets, ACLs, or source permissions were changed during this measurement.
