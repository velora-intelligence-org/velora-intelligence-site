import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const API = "https://api.grants.gov/v1/api/search2";
const SOURCE = "Grants.gov Applicant Search API";
const SOURCE_URL = "https://api.grants.gov/v1/api/search2";
const TERMS_URL = "https://www.grants.gov/terms-and-conditions";

function txt(v: unknown): string {
  if (v == null) return "";
  if (Array.isArray(v)) return v.map(txt).filter(Boolean).join(", ");
  if (typeof v === "object") return Object.values(v as Record<string, unknown>).map(txt).filter(Boolean).join(", ");
  return String(v).trim();
}
function parseUsDate(v: unknown): string | null {
  const s = txt(v);
  const m = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  if (!m) return null;
  const month = Number(m[1]), day = Number(m[2]), year = Number(m[3]);
  const d = new Date(Date.UTC(year, month - 1, day));
  if (d.getUTCFullYear() !== year || d.getUTCMonth() !== month - 1 || d.getUTCDate() !== day) return null;
  return d.toISOString().slice(0, 10);
}
function detailUrl(id: unknown): string {
  const value = encodeURIComponent(txt(id));
  return "https://www.grants.gov/search-results-detail/" + value;
}
function errText(e: unknown): string {
  return e instanceof Error ? e.message : txt(e) || "Unknown Grants.gov discovery error";
}
async function searchPage(startRecordNum: number) {
  const response = await fetch(API, {
    method: "POST",
    headers: { "Accept": "application/json", "Content-Type": "application/json", "User-Agent": "VeloraGlobalDiscovery/1.0" },
    body: JSON.stringify({
      rows: 100,
      startRecordNum,
      keyword: "",
      oppStatuses: "forecasted|posted",
      searchOnly: false
    }),
    signal: AbortSignal.timeout(25000)
  });
  const raw = await response.text();
  if (!response.ok) throw new Error("Grants.gov HTTP " + response.status + ": " + raw.slice(0, 400));
  const payload = JSON.parse(raw);
  if (Number(payload?.errorcode) !== 0 || !payload?.data || !Array.isArray(payload.data.oppHits)) {
    throw new Error("Grants.gov returned an unexpected search response: " + raw.slice(0, 500));
  }
  return {
    hits: payload.data.oppHits as Record<string, unknown>[],
    hitCount: Number(payload.data.hitCount || 0)
  };
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    const started = new Date().toISOString();
    const runKey = crypto.randomUUID();
    let runId: string | null = null;
    const pages: Record<string, unknown>[] = [];
    const rows: Record<string, unknown>[] = [];
    let hitCount = 0;
    let fetchedCount = 0;
    let candidateCount = 0;
    let insertedCount = 0;
    let rejectedCount = 0;
    try {
      const registryId = await assertScheduledSourceAllowed(db, ORG_ID, SOURCE, SOURCE_URL, ["opportunity_id", "title", "agency", "open_date", "close_date"]);

      const { data: run, error: runError } = await db.from("sector_source_runs").insert({
        organization_id: ORG_ID,
        source_registry_id: registryId,
        source_name: SOURCE,
        importer_key: "grantsgov",
        trigger_type: "scheduled",
        status: "running",
        idempotency_key: runKey,
        lease_token: runKey,
        heartbeat_at: started,
        attempt_number: 1,
        started_at: started,
        created_by: null
      }).select("id").single();
      if (runError) throw runError;
      runId = run.id;

      let start = 0;
      const maxRecordsPerRun = 2000;
      while (start < maxRecordsPerRun) {
        const page = await searchPage(start);
        const { data: heartbeatOk, error: heartbeatError } = await db.rpc("velora_heartbeat_source_run", {
          p_run_id: runId,
          p_lease_token: runKey
        });
        if (heartbeatError) throw heartbeatError;
        if (heartbeatOk !== true) throw new Error("Grants.gov importer lost ownership of its source run during pagination.");
        if (start === 0) hitCount = page.hitCount;
        pages.push(...page.hits);
        fetchedCount = pages.length;
        if (page.hits.length < 100 || start + page.hits.length >= hitCount) break;
        start += page.hits.length;
      }

      const now = new Date().toISOString();
      const seen = new Set<string>();
      for (const hit of pages) {
        const id = txt(hit.id);
        const title = txt(hit.title);
        if (!id || !title || seen.has(id)) continue;
        seen.add(id);
        const openDate = txt(hit.openDate);
        const closeDate = txt(hit.closeDate);
        const agency = txt(hit.agencyName) || "US federal agency";
        const evidence = [
          "Grants.gov opportunity ID: " + id,
          "Agency: " + agency,
          "Open date (source text): " + (openDate || "not supplied"),
          "Close date (source text): " + (closeDate || "not supplied"),
          "Applicant eligibility: not assessed; inspect original notice"
        ].join(" | ").slice(0, 3000);
        rows.push({
          organization_id: ORG_ID,
          created_by: null,
          sector: "public_sector",
          opportunity_type: "Grant opportunity",
          title: title.slice(0, 500),
          buyer_or_counterparty: agency,
          country: "United States — source jurisdiction; applicant eligibility unknown",
          description: evidence,
          eligibility_summary: "Not assessed. Source jurisdiction is the United States; applicant type, foreign-entity eligibility, co-funding and other restrictions must be confirmed in the original notice.",
          deadline_at: null,
          published_at: null,
          source_name: SOURCE,
          source_url: detailUrl(id),
          evidence_excerpt: evidence,
          evidence_captured_at: now,
          source_record_id: id,
          status: "new",
          eligibility_status: "unassessed",
          match_score: 0,
          match_explanation: {
            method: "Unfiltered source ingestion; no founder-profile, country, language, CV or capability matching",
            source_close_date_text: closeDate || null,
            source_open_date_text: openDate || null,
            applicant_eligibility_verified: false
          },
          duplicate_key: "GRANTSGOV:" + id,
          source_verified: false,
          next_action: "Open the official Grants.gov notice and confirm applicant types, foreign-entity eligibility, required registrations, funding terms, close date and submission requirements. No application has been submitted."
        });
      }
      candidateCount = rows.length;
      rejectedCount = Math.max(0, fetchedCount - candidateCount);

      let inserted = 0;
      for (let i = 0; i < rows.length; i += 50) {
        const { data: heartbeatOk, error: heartbeatError } = await db.rpc("velora_heartbeat_source_run", {
          p_run_id: runId,
          p_lease_token: runKey
        });
        if (heartbeatError) throw heartbeatError;
        if (heartbeatOk !== true) throw new Error("Grants.gov importer lost ownership before writing an opportunity batch.");
        const { data, error } = await db.from("sector_opportunities")
          .upsert(rows.slice(i, i + 50), { onConflict: "organization_id,duplicate_key", ignoreDuplicates: true })
          .select("id");
        if (error) throw error;
        inserted += data?.length ?? 0;
        insertedCount = inserted;
      }

      const { data: finalized, error: ledgerError } = await db.rpc("velora_finalize_source_run", {
        p_run_id: runId,
        p_lease_token: runKey,
        p_status: "succeeded",
        p_fetched_count: pages.length,
        p_candidate_count: rows.length,
        p_inserted_count: inserted,
        p_duplicate_count: Math.max(0, rows.length - inserted),
        p_rejected_count: Math.max(0, pages.length - rows.length),
        p_error_count: 0,
        p_error_summary: null,
        p_next_retry_at: null,
        p_result_summary: {
          source_hit_count: hitCount,
          pages_requested: Math.ceil(pages.length / 100),
          records_returned: pages.length,
          stored_records: rows.length,
          inserted,
          duplicates_or_existing: Math.max(0, rows.length - inserted),
          max_records_per_run: maxRecordsPerRun,
          statuses: ["posted", "forecasted"]
        }
      });
      if (ledgerError) throw ledgerError;
      if (finalized !== true) throw new Error("Grants.gov importer lost ownership before finalization.");

      return Response.json({
        ok: true,
        importer: "Grants.gov",
        run_id: runId,
        source_hit_count: hitCount,
        records_returned: pages.length,
        valid_records: rows.length,
        inserted,
        duplicates_or_existing: Math.max(0, rows.length - inserted),
        note: "Unfiltered source ingestion. Forecasted and posted records are not independently verified; applicant eligibility and deadlines must be confirmed from the original notice."
      });
    } catch (e) {
      const message = errText(e);
      let finalizationError: string | null = null;
      if (runId) {
        const { data: finalized, error: finalizeError } = await db.rpc("velora_finalize_source_run", {
          p_run_id: runId,
          p_lease_token: runKey,
          p_status: "failed",
          p_fetched_count: fetchedCount,
          p_candidate_count: candidateCount,
          p_inserted_count: insertedCount,
          p_duplicate_count: Math.max(0, candidateCount - insertedCount),
          p_rejected_count: rejectedCount,
          p_error_count: 1,
          p_error_summary: message.slice(0, 1000),
          p_next_retry_at: new Date(Date.now() + 15 * 60 * 1000).toISOString(),
          p_result_summary: {
            partial: true,
            fetched_count: fetchedCount,
            candidate_count: candidateCount,
            inserted_count: insertedCount,
            rejected_count: rejectedCount
          }
        });
        if (finalizeError) finalizationError = finalizeError.message;
        else if (finalized !== true) finalizationError = "Source-run failure finalization did not confirm lease ownership.";
        if (finalizationError) console.error("Grants.gov source-run failure finalization failed:", finalizationError);
      }

      return Response.json({ ok: false, importer: "Grants.gov", run_id: runId, error: message, finalization_error: finalizationError }, { status: 502 });
    }
  })
};
