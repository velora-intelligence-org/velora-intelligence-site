import { withSupabase } from "npm:@supabase/server@1";
import { captureRunLedgerFailure } from "./run-ledger.ts";
import { sha256ResponsePages, signSourceRunManifest, sourceRunManifestFields } from "../_shared/source-run-attestation.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const API = "https://api.ted.europa.eu/v3/notices/search";
const SOURCE = "TED Europe public procurement Search API";
const SOURCE_URL = API;
const ADAPTER_VERSION = "ted-notices-v1";
const TERMS_URL = "https://docs.ted.europa.eu/api/latest/search.html";
const FIELDS = [
  "publication-number", "notice-type", "notice-title", "buyer-name",
  "buyer-country", "publication-date", "deadline-receipt-tender-date-lot",
  "estimated-value-proc", "estimated-value-cur-proc", "classification-cpv"
];

const SECTORS: [string, string[]][] = [
  ["real_estate", ["real estate", "property", "housing", "building", "land development"]],
  ["aviation", ["aviation", "airport", "aircraft", "aerospace", "air navigation"]],
  ["energy", ["energy", "oil", "gas", "power", "electricity", "solar", "renewable", "grid", "pipeline"]],
  ["construction", ["construction", "infrastructure", "road", "bridge", "civil works"]],
  ["technology", ["software", "artificial intelligence", "cybersecurity", "data center", "digital", "information technology", "cloud"]],
  ["finance", ["banking", "finance", "insurance", "fintech", "payment"]],
  ["agriculture", ["agriculture", "farm", "food processing", "irrigation", "livestock"]],
  ["healthcare", ["healthcare", "hospital", "medical", "pharmaceutical", "clinic", "diagnostic"]],
  ["transport", ["transport", "logistics", "fleet", "railway", "rail", "truck", "freight"]],
  ["maritime", ["maritime", "port", "shipping", "vessel", "shipyard", "harbour", "harbor"]],
  ["manufacturing", ["manufacturing", "factory", "industrial plant", "production line"]],
  ["mining", ["mining", "minerals", "quarry", "geological", "ore"]],
  ["telecoms", ["telecommunications", "telecom", "broadband", "fiber optic", "fibre optic", "mobile network", "5g"]],
  ["education", ["education", "school", "university", "training", "vocational", "research"]],
  ["professional_services", ["consulting", "feasibility study", "technical assistance", "advisory", "professional services"]],
  ["hospitality", ["hotel", "hospitality", "tourism", "resort", "travel"]],
  ["public_sector", ["government", "municipal", "public sector", "ministry", "public works"]]
];

function asText(value: unknown): string {
  if (value == null) return "";
  if (typeof value === "string" || typeof value === "number") return String(value);
  if (Array.isArray(value)) return value.map(asText).filter(Boolean).join("; ");
  if (typeof value === "object") {
    const obj = value as Record<string, unknown>;
    return Object.entries(obj).map(([language, localized]) => { const text = asText(localized); return text ? language + ": " + text : ""; }).filter(Boolean).join("; ");
  }
  return "";
}
function asList(value: unknown): string[] {
  return Array.isArray(value) ? value.map(asText).filter(Boolean) : value == null ? [] : [asText(value)].filter(Boolean);
}
function classify(value: string) {
  const source = value.toLowerCase();
  let best: { sector: string; hits: string[] } = { sector: "public_sector", hits: [] };
  for (const [sector, words] of SECTORS) {
    const hits = words.filter((word) => source.includes(word));
    if (hits.length > best.hits.length) best = { sector, hits };
  }
  return best;
}
function toIso(value: unknown): string | null {
  if (!value) return null;
  let input = String(value).trim();
  if (/^\d{4}-\d{2}-\d{2}[+-]\d{2}:\d{2}$/.test(input)) {
    input = input.replace(/([+-]\d{2}:\d{2})$/, "T00:00:00$1");
  }
  const date = new Date(input);
  return Number.isNaN(date.getTime()) ? null : date.toISOString();
}
function noticeUrl(notice: Record<string, unknown>, publication: string): string {
  const links = (notice.links ?? {}) as Record<string, unknown>;
  const html = links.html ?? links.HTML ?? links;
  const candidate = asText(html);
  if (/^https:\/\//i.test(candidate)) return candidate;
  return "https://ted.europa.eu/en/notice/-/detail/" + encodeURIComponent(publication);
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    // Fail closed: scheduled fetches require an approved, enabled, healthy registry row.
    const { data: sourceGate, error: sourceGateError } = await db.from("sector_source_registry")
      .select("id,enabled,rights_status,health_status,adapter_version")
      .eq("organization_id", ORG_ID).eq("source_name", SOURCE).eq("source_url", SOURCE_URL)
      .maybeSingle();
    if (sourceGateError) return Response.json({ ok:false, skipped:true, error:"Could not verify TED source permission gate." }, { status:503 });
    if (!sourceGate || sourceGate.enabled !== true || sourceGate.rights_status !== "open_data" || sourceGate.adapter_version !== ADAPTER_VERSION || !["healthy", "degraded"].includes(sourceGate.health_status)) {
      return Response.json({ ok:true, skipped:true, reason:"TED source is not enabled, healthy, and approved for open-data reuse; no API request was made." });
    }
    const body = await req.json().catch(() => ({}));
    const triggerType = body?.trigger_type === "manual_authenticated" ? "manual" : "scheduled";
    const days = Math.max(1, Math.min(30, Number(body.days) || 1));
    const limit = Math.max(1, Math.min(250, Number(body.limit) || 250));
    const since = new Date(Date.now() - days * 86400000).toISOString().slice(0, 10).replace(/-/g, "");
    const requestedQuery = "publication-date>=" + since + " AND notice-type=cn-standard";
    const now = new Date().toISOString();
    const fields = FIELDS;
    const runKey = crypto.randomUUID();
    let runId: string | null = null;
    let leaseUpdatedAt: string | null = null;
    let publisherFetchFailed = false;

    try {
      const { data: run, error: runError } = await db.from("sector_source_runs").insert({
        organization_id: ORG_ID, source_registry_id: sourceGate.id, source_name: SOURCE, importer_key: "ted",
        trigger_type: triggerType, status: "running", idempotency_key: runKey,
        attempt_number: 1, started_at: now, created_by: null
      }).select("id").single();
      if (runError) throw runError;
      runId = run.id;
      let { data: state, error: stateError } = await db.from("ted_iteration_state")
        .select("*").eq("organization_id", ORG_ID).eq("source_name", SOURCE)
        .eq("query_text", requestedQuery).eq("status", "running")
        .order("started_at", { ascending: true }).limit(1).maybeSingle();
      if (stateError) throw stateError;
      if (state) {
        // Use updated_at as a short lease so a second scheduler invocation cannot
        // process the same iteration cursor while the first worker is active.
        const leaseMs = 15 * 60 * 1000;
        const lastUpdatedAt = Date.parse(String(state.updated_at));
        if (!Number.isFinite(lastUpdatedAt) || Date.now() - lastUpdatedAt < leaseMs) {
          if (runId) {
            const { data: skipLedger, error: skipLedgerError } = await db.from("sector_source_runs").update({
              status: "skipped", fetched_count: 0, candidate_count: 0, inserted_count: 0,
              duplicate_count: 0, completed_at: new Date().toISOString(),
              result_summary: { skipped: true, reason: "TED iteration is already leased by an active worker", state_id: state.id }
            }).eq("id", runId).eq("status", "running").select("id").maybeSingle();
            if (skipLedgerError) throw skipLedgerError;
            if (!skipLedger) throw new Error("TED skipped-run ledger update matched no row.");
          }
          return Response.json({
            ok: true, importer: "TED", skipped: true,
            reason: "An active worker currently owns the TED iteration lease.",
            state_id: state.id
          });
        }

        // Compare-and-set the lease. If another worker claimed it first, this
        // update returns no row and this invocation exits without fetching TED.
        const claimedAt = new Date().toISOString();
        const { data: claimedState, error: claimError } = await db.from("ted_iteration_state")
          .update({ updated_at: claimedAt })
          .eq("id", state.id).eq("status", "running").eq("updated_at", state.updated_at)
          .select("id").maybeSingle();
        if (claimError) throw claimError;
        if (!claimedState) {
          if (runId) {
            const { data: skipLedger, error: skipLedgerError } = await db.from("sector_source_runs").update({
              status: "skipped", fetched_count: 0, candidate_count: 0, inserted_count: 0,
              duplicate_count: 0, completed_at: new Date().toISOString(),
              result_summary: { skipped: true, reason: "TED iteration lease was claimed by another worker", state_id: state.id }
            }).eq("id", runId).select("id").maybeSingle();
            if (skipLedgerError) throw skipLedgerError;
            if (!skipLedger) throw new Error("TED skipped-run ledger update matched no row.");
          }
          return Response.json({
            ok: true, importer: "TED", skipped: true,
            reason: "Another worker claimed the TED iteration before this invocation.",
            state_id: state.id
          });
        }
        state = { ...state, updated_at: claimedAt };
      }
      if (!state) {
        const { data: recentCompleted, error: completedError } = await db.from("ted_iteration_state")
          .select("id,updated_at,notices_fetched,pages_fetched")
          .eq("organization_id", ORG_ID).eq("source_name", SOURCE)
          .eq("query_text", requestedQuery).eq("status", "completed")
          .gte("updated_at", new Date(Date.now() - 4 * 60 * 60 * 1000).toISOString())
          .order("updated_at", { ascending: false }).limit(1).maybeSingle();
        if (completedError) throw completedError;
        if (recentCompleted) {
          if (runId) {
            const { data: recentSkipLedger, error: recentSkipLedgerError } = await db.from("sector_source_runs").update({
              status: "skipped", fetched_count: 0, candidate_count: 0, inserted_count: 0,
              duplicate_count: 0, completed_at: new Date().toISOString(),
              result_summary: { skipped: true, reason: "matching query completed within four hours", state_id: recentCompleted.id }
            }).eq("id", runId).select("id").maybeSingle();
            if (recentSkipLedgerError) throw recentSkipLedgerError;
            if (!recentSkipLedger) throw new Error("TED recent-skip ledger update matched no row.");
          }
          return Response.json({ ok: true, importer: "TED", skipped: true, reason: "matching query completed within four hours", state_id: recentCompleted.id });
        }
        const { data: created, error: createError } = await db.from("ted_iteration_state").insert({
          organization_id: ORG_ID, source_name: SOURCE, query_text: requestedQuery,
          fields, scope: "ALL", page_limit: limit, status: "running"
        }).select("*").single();
        if (createError) throw createError;
        state = created;
      }
      // Retain the lease version as a fencing token. A worker whose lease is
      // reclaimed later must not be able to commit an older pagination cursor.
      leaseUpdatedAt = String(state.updated_at);
      const query = state.query_text as string;
      const pageLimit = Number(state.page_limit) || limit;
      const rawResponsePages: Uint8Array[] = [];
      const fetchedAtMs = Date.now();
      let responseHttpStatus = 200;
      const requestPage = async (token: string | null) => {
        try {
          const payloadBody: Record<string, unknown> = {
            query, fields: state.fields, limit: pageLimit, scope: state.scope || "ALL",
            checkQuerySyntax: false, paginationMode: "ITERATION"
          };
          if (token) payloadBody.iterationNextToken = token;
          const response = await fetch(API, {
            method: "POST",
            headers: { "Content-Type": "application/json", "Accept": "application/json", "User-Agent": "VeloraScheduledDiscovery/1.0" },
            body: JSON.stringify(payloadBody),
            signal: AbortSignal.timeout(20000)
          });
          responseHttpStatus = response.status;
          const rawBytes = new Uint8Array(await response.arrayBuffer());
          rawResponsePages.push(rawBytes);
          const raw = new TextDecoder().decode(rawBytes);
          if (!response.ok) throw new Error("TED API HTTP " + response.status + " during iteration: " + raw.slice(0, 500));
          const payload = JSON.parse(raw);
          if (payload.timedOut) throw new Error("TED iteration query timed out.");
          return payload as Record<string, unknown>;
        } catch (error) {
          publisherFetchFailed = true;
          throw error;
        }
      };
      let token = (state.iteration_next_token as string | null) ?? null;
      let totalNoticeCount = state.first_total_notice_count == null ? null : Number(state.first_total_notice_count);
      const notices: Record<string, unknown>[] = [];
      let pagesFetched = 0;
      let iterationComplete = false;
      // Three sequential pages per invocation with a 20-second per-page timeout keep worst-case publisher wait bounded; the cursor is saved after successful upsert.
      for (let batchPage = 0; batchPage < 3; batchPage++) {
        const pagePayload = await requestPage(token);
        if (!Array.isArray(pagePayload.notices)) {
          publisherFetchFailed = true;
          throw new Error("TED returned an invalid notices collection.");
        }
        const pageNotices: Record<string, unknown>[] = pagePayload.notices as Record<string, unknown>[];
        if (totalNoticeCount == null && pagePayload.totalNoticeCount != null) {
          totalNoticeCount = Number(pagePayload.totalNoticeCount);
          if (!Number.isFinite(totalNoticeCount) || totalNoticeCount < 0) {
            publisherFetchFailed = true;
            throw new Error("TED returned an invalid totalNoticeCount.");
          }
        }
        if (pageNotices.length === 0) {
          iterationComplete = true;
          break;
        }
        notices.push(...pageNotices);
        pagesFetched++;
        token = typeof pagePayload.iterationNextToken === "string" ? pagePayload.iterationNextToken : null;
        if (!token) {
          publisherFetchFailed = true;
          throw new Error("TED returned notices without an iterationNextToken; refusing to mark the batch complete.");
        }
      }

      // Registry health is finalized after opportunity persistence and publisher
      // evidence. The iteration cursor commits next; only then is the run marked
      // succeeded as the final database write. Never rewrite administrator rights.

      const rows = [];
      for (const notice of notices) {
        const publication = asText(notice["publication-number"]).trim();
        if (!publication) continue;
        const title = asText(notice["notice-title"]) || ("TED notice " + publication);
        const buyer = asText(notice["buyer-name"]) || null;
        const countries = asList(notice["buyer-country"]);
        const cpv = asList(notice["classification-cpv"]);
        const deadlines = asList(notice["deadline-receipt-tender-date-lot"]);
        const deadline = deadlines.map(toIso).filter(Boolean).sort()[0] ?? null;
        const published = toIso(notice["publication-date"]);
        const rawValue = notice["estimated-value-proc"];
        const amount = rawValue != null && rawValue !== "" && Number.isFinite(Number(rawValue)) && Number(rawValue) >= 0 ? Number(rawValue) : null;
        const currency = asText(notice["estimated-value-cur-proc"]).toUpperCase();
        const link = noticeUrl(notice, publication);
        const evidence = [
          "Publication number: " + publication,
          "Notice title: " + title,
          buyer ? "Buyer: " + buyer : null,
          countries.length ? "Buyer country: " + countries.join(", ") : null,
          published ? "Publication date: " + published : null,
          deadlines.length ? "Tender deadline(s): " + deadlines.join(", ") : null,
          cpv.length ? "CPV classification: " + cpv.join(", ") : null
        ].filter(Boolean).join(" | ").slice(0, 2800);
        const match = classify(title + " " + (buyer ?? "") + " " + cpv.join(" "));
        rows.push({
          organization_id: ORG_ID, created_by: null, sector: match.sector,
          opportunity_type: "EU public procurement contract notice",
          title: title.slice(0, 240), buyer_or_counterparty: buyer,
          country: countries[0] || null, description: evidence,
          deadline_at: deadline, published_at: published, source_name: SOURCE,
          source_url: link, evidence_excerpt: evidence, evidence_captured_at: now,
          source_record_id: publication, estimated_value: amount,
          currency: /^[A-Z]{3}$/.test(currency) ? currency : null,
          status: "new", eligibility_status: "unknown", match_score: 0,
          match_explanation: {
            method: "TED notice import; deterministic keyword classification",
            sector_keyword_hits: match.hits, cpv_codes: cpv,
            buyer_countries: countries, eligibility_verified: false, review_required: true
          },
          duplicate_key: "TED:" + publication, source_verified: false,
          next_action: "Review the original notice, Nigerian bidder eligibility, place of performance, consortium options, registration requirements and deadline."
        });
      }

      let inserted = 0;
      for (let offset = 0; offset < rows.length; offset += 50) {
        const { data, error } = await db.from("sector_opportunities")
          .upsert(rows.slice(offset, offset + 50), { onConflict: "organization_id,duplicate_key", ignoreDuplicates: true })
          .select("id");
        if (error) throw error;
        inserted += data?.length ?? 0;
      }
      // The exact raw response digest is signed with this run's identity and outcome.
      const evidenceDigest = await sha256ResponsePages(rawResponsePages);

      const stateUpdate = {
        iteration_next_token: token,
        pages_fetched: Number(state.pages_fetched || 0) + pagesFetched,
        notices_fetched: Number(state.notices_fetched || 0) + notices.length,
        first_total_notice_count: totalNoticeCount,
        status: iterationComplete ? "completed" : "running",
        updated_at: new Date().toISOString(),
        completed_at: iterationComplete ? new Date().toISOString() : null,
        last_error: null
      };
      if (!runId || !leaseUpdatedAt) throw new Error("TED run or iteration lease is missing at finalization.");
      const keyId = Deno.env.get("VELORA_SOURCE_ATTESTATION_KEY_ID");
      const keyHex = Deno.env.get("VELORA_SOURCE_ATTESTATION_KEY_HEX");
      if (!keyId || !keyHex) throw new Error("TED source-run attestation key is not configured; run remains unfinalized.");
      const completedAtMs = Date.now();
      const manifest = {
        protocolVersion: "1" as const, keyId, organizationId: ORG_ID,
        sourceRegistryId: sourceGate.id, runId, importerKey: "ted",
        sourceName: SOURCE, officialEndpoint: SOURCE_URL, adapterVersion: ADAPTER_VERSION,
        responseSha256: evidenceDigest, fetchedAtMs, completedAtMs,
        httpStatus: responseHttpStatus, fetchedCount: notices.length, parsedCount: notices.length,
        candidateCount: rows.length, insertedCount: inserted,
        duplicateCount: Math.max(0, rows.length - inserted),
        rejectedCount: Math.max(0, notices.length - rows.length), errorCount: 0,
        nonce: crypto.randomUUID().replaceAll("-", "")
      };
      const attestationFields = sourceRunManifestFields(manifest);
      const attestationSignature = await signSourceRunManifest(manifest, keyHex);
      const { data: finalized, error: finalizationError } = await db.rpc("finalize_ted_import_run_attested", {
        p_fields: attestationFields,
        p_signature_hex: attestationSignature,
        p_run_id: runId,
        p_state_id: state.id,
        p_lease_updated_at: leaseUpdatedAt,
        p_iteration_next_token: token,
        p_pages_fetched: stateUpdate.pages_fetched,
        p_notices_fetched: stateUpdate.notices_fetched,
        p_first_total_notice_count: totalNoticeCount,
        p_iteration_status: stateUpdate.status,
        p_iteration_completed_at: stateUpdate.completed_at,
        p_fetched_count: notices.length,
        p_candidate_count: rows.length,
        p_inserted_count: inserted,
        p_duplicate_count: Math.max(0, rows.length - inserted),
        p_rejected_count: Math.max(0, notices.length - rows.length),
        p_result_summary: {
          finalization_confirmed: true, query, requested_days: days, limit: pageLimit, pages_fetched_this_batch: pagesFetched,
          cumulative_pages_fetched: stateUpdate.pages_fetched, total_matching_notices: totalNoticeCount,
          retrieved_notices_this_batch: notices.length, cumulative_retrieved_notices: stateUpdate.notices_fetched,
          pagination_mode: "ITERATION", iteration_complete: iterationComplete, state_id: state.id
        }
      });
      if (finalizationError) throw finalizationError;
      if (!finalized) throw new Error("TED atomic finalizer returned no result.");
      return Response.json({
        ok: true, importer: "TED", organization_id: ORG_ID, run_id: runId, state_id: state.id,
        notices_returned: notices.length, valid_records: rows.length,
        inserted, duplicates_or_existing: Math.max(0, rows.length - inserted),
        total_matching_notices: totalNoticeCount, pages_fetched_this_batch: pagesFetched,
        cumulative_pages_fetched: stateUpdate.pages_fetched, iteration_complete: iterationComplete,
        checked_at: now, note: "Imported records remain unverified; eligibility is unknown. Review each notice before pursuing it."
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Scheduled TED import failed.";
      let runLedgerFailure: string | null = null;
      if (runId) {
        runLedgerFailure = await captureRunLedgerFailure(() =>
          db.from("sector_source_runs").update({
            status: "failed", error_count: 1, error_summary: message.slice(0, 1000),
            completed_at: new Date().toISOString(),
            next_retry_at: new Date(Date.now() + 15 * 60 * 1000).toISOString()
          }).eq("id", runId).select("id").maybeSingle()
        );
      }
      // Preserve the cursor for transient errors; only mark failed for an invalid/expired cursor if TED reports it.
      // A deliberate refusal to exceed the documented query cap is not a source outage.
      // Do not mutate administrator-controlled source enablement or rights here.
      // Only a failed publisher request/response validation degrades source health.
      // Database persistence failures leave the last successful publisher health intact.
      let registryHealthFailure: string | null = null;
      if (publisherFetchFailed) {
        registryHealthFailure = await captureRunLedgerFailure(() =>
          db.from("sector_source_registry").update({
            health_status: "degraded", last_checked_at: now, last_error: message.slice(0, 1000)
          }).eq("organization_id", ORG_ID).eq("source_name", SOURCE).eq("source_url", SOURCE_URL)
            .eq("enabled", true).eq("rights_status", "open_data").select("id").maybeSingle()
        );
      }
      return Response.json({
        ok: false, importer: "TED", error: message,
        run_ledger_update_error: runLedgerFailure,
        registry_health_update_error: registryHealthFailure,
        checked_at: now
      }, { status: 502 });
    }
  })
};