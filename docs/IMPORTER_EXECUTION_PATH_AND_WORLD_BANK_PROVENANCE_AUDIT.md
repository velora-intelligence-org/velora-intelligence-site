# Importer Execution-Path Review and World Bank Provenance RPC Audit

**Audit date:** 2026-12-26  
**Project:** `gecptrxvdjwdtlktmmry`  
**Scope:** Read-only inspection of deployed importer execution paths and the World Bank provenance RPC. No source requests, writes, migrations, or deployments were performed.

## Executive findings

The five inspected scheduled importers have materially different evidence quality and write ordering. A common evidence writer must not be inserted at a single generic "success" point without preserving source-specific results.

Two important implementation defects/risks were identified:

1. **TED writes the registry's `health_status='healthy'` and `last_success_at` before opportunity persistence and final run completion.** A later database error can leave the registry appearing healthy even though the import did not complete.
2. **The World Bank provenance RPC marks `title_match=true` without comparing a returned title against the stored opportunity title.** The function does confirm that the official API response included the notice ID, but its stored evidence overstates the validation actually performed. It also updates opportunity verification before the source-run row is finalized, so a later run-finalization failure can leave provenance flags set.

A third clear issue: the deployed USTDA function returns a paused response before all importer code. The subsequent fetch/write implementation is unreachable in the deployed version inspected. Its code below the return must not be treated as active ingestion.

## Source-specific execution paths

### TED Europe — v14

- Auth: scheduler-secret wrapper; `ctx.supabaseAdmin`.
- Preflight: exact organization/source name/endpoint lookup; requires enabled, `open_data`, healthy.
- Fetch: sequential TED API iteration pages; response HTTP status checked; JSON parsed; timeout flag checked; page records collected.
- Parser: publication number required for stored rows; titles, buyer, countries, CPV, deadline and dates normalized.
- Registry write: upserts registry as healthy at line 174, **before** opportunity upserts at line 232.
- Persistence: opportunity upserts in batches of 50.
- Run finalization: iteration cursor/state updated, then source-run row marked succeeded.
- Key risks: premature registry healthy state; page-level response validation is present but no explicit schema validation beyond shape handling; run success is only recorded after persistence, but registry health is not atomic with it.

**Evidence insertion point:** after all opportunity upserts, successful iteration-state update, and successful source-run finalization. Prefer recording page-level fetch evidence and aggregate persistence evidence; do not infer source-wide eligibility or notice status.

### World Bank — v17

- Auth: scheduler-secret wrapper; `ctx.supabaseAdmin`.
- Preflight: registry enabled, `open_data`, healthy.
- Fetch: currently one latest-page request; HTTP status checked; JSON parsed; result shape normalized.
- Parser: rows require title, notice ID and canonical source URL; contract-award notices excluded; date/country/project fields normalized.
- Persistence: opportunity upserts in batches of 50.
- Provenance RPC: calls `public.mark_worldbank_source_verified(p_notice_ids, p_verified_at)`.
- Run finalization: marks source-run succeeded after RPC.

**Evidence insertion point:** only after opportunity persistence and successful run finalization. Separate feed-fetch evidence from record-provenance evidence.

**Important semantic limitation:** the RPC's intended meaning is *official dataset provenance only*, not open status, deadline validity, applicant eligibility, or bidder qualification.

### Remote-work discovery — v24

- Auth: scheduler-secret wrapper; `ctx.supabaseAdmin`.
- Aggregate run: one `sector_source_runs` row for multiple publishers.
- Publisher behavior: Remote OK deliberately returns an empty skipped result; Jobicy and Himalayas are polled only when their registry gates permit and the hourly interval has elapsed.
- Fetch helpers catch errors per feed and return feed-level errors instead of failing the entire invocation.
- Parser: source-specific extraction, canonical link checks, duplicate suppression, expiry and recency filters.
- Persistence: enriches selected existing descriptions, then batch-upserts new rows.
- Run finalization: aggregate run status is partial when any feed errors, otherwise succeeded.

**Evidence insertion point:** record each publisher independently after its own successful fetch/parser and successful persistence. The aggregate run row is insufficient to prove each publisher succeeded. A skipped publisher must have no fetch-success evidence. A partial aggregate run must not cause failed/skipped publishers to inherit success from other feeds.

### Grants.gov — v9

- Auth: scheduler-secret wrapper; `ctx.supabaseAdmin`.
- Registry: creates/upserts a registry row as enabled and `not_tested` before the API request.
- Fetch: paginated API calls, up to 2,000 records per run; HTTP status checked in the search helper; response parsed.
- Parser: deduplicates IDs; retains posted and forecasted opportunities; stores applicant eligibility as unassessed.
- Persistence: batch upserts opportunities.
- Registry success: writes healthy and last-success timestamps after persistence.
- Run finalization: marks run succeeded after registry update.

**Evidence insertion point:** after persistence and successful run finalization. Keep the registry's permission/review state administrator-controlled; the importer should not create or enable a source row as a side effect of running. Registry discovery/configuration should be a separate reviewed operation.

### USTDA — v8

- Auth: scheduler-secret wrapper; `ctx.supabaseAdmin`.
- Deployed handler returns `paused:true` immediately after the POST check, stating no feed was fetched and no records changed.
- The remaining fetch/parser/registry/run code is unreachable in this deployed version.

**Disposition:** exclude USTDA from active evidence-writer integration. Keep it paused until commercial-reuse and bidder-eligibility review is completed and a deliberate, reviewed deployment removes the early return.

## World Bank RPC database inspection

Function: `public.mark_worldbank_source_verified(text[], timestamptz)`

Read-only catalog inspection found:
- Owner: `postgres`
- `SECURITY DEFINER`: true
- Function search path: `public, pg_temp`
- Effective EXECUTE roles observed: `postgres`, `service_role` only
- It updates only rows in the fixed Velora organization, fixed World Bank source name, with supplied IDs, World Bank project URL prefix, and `source_verified=false`.
- It sets `source_verified=true` and writes a `source_verification` JSON object.

### Defect: asserted title match is not checked

The function writes `'title_match', true` unconditionally. Its WHERE clause checks the source record ID and URL prefix but does not compare the opportunity title with the API-returned title. The API response is not passed to the function, only IDs and a timestamp.

**Required correction before relying on the title-match claim:**
- Pass a bounded array of structured pairs (notice ID + normalized returned title + canonical official URL), or preferably perform the comparison in a trusted server-side procedure using persisted fetch evidence.
- Compare normalized API title to the stored title; record exact comparison method and outcome.
- Do not set `title_match=true` unless the comparison actually passed.
- Consider renaming the status to `official_dataset_record_confirmed` and preserving title match as a separately computed field.
- Keep all applicant eligibility, current status, deadline validity and award status separate.

### Hardening

- Current EXECUTE grants are narrow; preserve that restriction and add a regression test proving anon/authenticated cannot execute.
- Because this is SECURITY DEFINER, prefer an empty search_path with fully schema-qualified object references, and verify function ownership and grants after migration.
- Validate the supplied timestamp or generate it server-side; do not accept arbitrary historical/future timestamps as authoritative evidence.
- Keep batch size bound and organization/source scoping.
- Ensure source provenance changes and run finalization are transactionally consistent, or design an explicit reconciliation state so a failed finalization cannot leave misleading verification flags.

## Common trusted-evidence writer contract

Candidate initial callers: TED, World Bank, Remote-work (per publisher, not aggregate), and Grants.gov. USTDA is excluded while paused. NOCOPO/OCDS remains excluded because it uses user-context authentication and the public key.

Minimum evidence fields:
- organization ID and immutable source registry UUID;
- exact canonical endpoint and source record identifier where applicable;
- importer function slug and deployed version;
- adapter/parser version or source-code digest;
- fetch start/end timestamps;
- HTTP status and content type;
- response digest or bounded manifest digest;
- parser/schema validation outcome and counts;
- persisted/updated record counts and affected opportunity IDs or bounded manifest;
- run ID and idempotency/correlation key;
- evidence type (health probe, content fetch, parser validation, persistence, record provenance);
- explicit limitations (for example, eligibility not assessed).

The writer must reject caller-supplied claims not grounded in the actual importer execution. It must not set `live_verified` merely because an importer returned HTTP 200 or wrote records.

## Non-actions and limitations

- No deployed code changed.
- No database objects, grants, RLS policies or data changed.
- No live publisher endpoints were contacted.
- No evidence rows were written.
- This is source-code/catalog review only; it does not prove the current secrets, scheduler invocations, or production data freshness.
