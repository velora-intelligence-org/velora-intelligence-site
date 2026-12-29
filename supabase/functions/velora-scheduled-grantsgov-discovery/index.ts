import { withSupabase } from "npm:@supabase/server@1";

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
    let registryId: string | null = null;
    try {
      const { data: registry, error: registryError } = await db.from("sector_source_registry")
        .select("id,enabled,rights_status,health_status")
        .eq("organization_id", ORG_ID)
        .eq("source_name", SOURCE)
        .eq("source_url", SOURCE_URL)
        .maybeSingle();
      if (registryError) throw registryError;
      if (!registry || registry.enabled !== true || registry.rights_status !== "open_data" || registry.health_status !== "healthy") {
        return Response.json({
          ok: false,
          importer: "Grants.gov",
          blocked: true,
          reason: "Source is not explicitly enabled, rights-approved and healthy in the source registry. No publisher request was made."
        }, { status: 409 });
      }
      registryId = registry.id;

      const { error: checkedError } = await db.from("sector_source_registry").update({
        last_checked_at: started,
        last_error: null
      }).eq("id", registryId);
      if (checkedError) throw checkedError;

      const { data: run, error: runError } = await db.from("sector_source_runs").insert({
        organization_id: ORG_ID,
        source_registry_id: registry.id,
        source_name: SOURCE,
        importer_key: "grantsgov",
        trigger_type: "scheduled",
        status: "running",
        idempotency_key: runKey,
        attempt_number: 1,
        started_at: started,
        created_by: null
      }).select("id").single();
      if (runError) throw runError;
      runId = run.id;

      const pages = [];
      let start = 0;
      let hitCount = 0;
      const maxRecordsPerRun = 2000;
      while (start < maxRecordsPerRun) {
        const page = await searchPage(start);
        if (start === 0) hitCount = page.hitCount;
        pages.push(...page.hits);
        if (page.hits.length < 100 || start + page.hits.length >= hitCount) break;
        start += page.hits.length;
      }

      const now = new Date().toISOString();
      const seen = new Set<string>();
      const rows = [];
      for (const hit of pages) {
        const id = txt(hit.id);
        const title = txt(hit.title);
        if (!id || !title || seen.has(id)) continue;
        seen.add(id);
        const status = txt(hit.oppStatus).toLowerCase();
        if (status !== "posted" && status !== "forecasted") continue;
        const openDate = txt(hit.openDate);
        const closeDate = txt(hit.closeDate);
        const agency = txt(hit.agencyName) || txt(hit.agencyCode) || "US federal agency";
        const aln = txt(hit.alnist);
        const evidence = [
          "Grants.gov opportunity ID: " + id,
          "Opportunity number: " + txt(hit.number),
          "Source status: " + status,
          "Agency: " + agency,
          "Open date (source text): " + (openDate || "not supplied"),
          "Close date (source text): " + (closeDate || "not supplied"),
          "ALN/program identifiers: " + (aln || "not supplied"),
          "Document type: " + txt(hit.docType),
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
            source_status: status,
            source_close_date_text: closeDate || null,
            source_open_date_text: openDate || null,
            applicant_eligibility_verified: false
          },
          duplicate_key: "GRANTSGOV:" + id,
          source_verified: false,
          next_action: "Open the official Grants.gov notice and confirm applicant types, foreign-entity eligibility, required registrations, funding terms, close date and submission requirements. No application has been submitted."
        });
      }

      let inserted = 0;
      for (let i = 0; i < rows.length; i += 50) {
        const { data, error } = await db.from("sector_opportunities")
          .upsert(rows.slice(i, i + 50), { onConflict: "organization_id,duplicate_key", ignoreDuplicates: true })
          .select("id");
        if (error) throw error;
        inserted += data?.length ?? 0;
      }

      const completed = new Date().toISOString();
      const { error: registryUpdateError } = await db.from("sector_source_registry").update({
        last_checked_at: completed,
        last_success_at: completed,
        last_error: null
      }).eq("id", registryId);
      if (registryUpdateError) throw registryUpdateError;

      const { error: ledgerError } = await db.from("sector_source_runs").update({
        status: "succeeded",
        fetched_count: pages.length,
        candidate_count: rows.length,
        inserted_count: inserted,
        duplicate_count: Math.max(0, rows.length - inserted),
        rejected_count: Math.max(0, pages.length - rows.length),
        completed_at: completed,
        result_summary: {
          source_hit_count: hitCount,
          pages_requested: Math.ceil(pages.length / 100),
          records_returned: pages.length,
          stored_records: rows.length,
          inserted,
          duplicates_or_existing: Math.max(0, rows.length - inserted),
          max_records_per_run: maxRecordsPerRun,
          statuses: ["posted", "forecasted"]
        }
      }).eq("id", runId);
      if (ledgerError) throw ledgerError;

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
      if (runId) {
        await db.from("sector_source_runs").update({
          status: "failed",
          error_count: 1,
          error_summary: message.slice(0, 1000),
          completed_at: new Date().toISOString(),
          next_retry_at: new Date(Date.now() + 15 * 60 * 1000).toISOString()
        }).eq("id", runId);
      }
      if (registryId) {
        await db.from("sector_source_registry").update({
          health_status: "degraded",
          last_checked_at: new Date().toISOString(),
          last_error: message.slice(0, 1000)
        }).eq("id", registryId);
      }
      return Response.json({ ok: false, importer: "Grants.gov", run_id: runId, error: message }, { status: 502 });
    }
  })
};
