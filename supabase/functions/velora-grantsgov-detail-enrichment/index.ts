import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE = "Grants.gov Applicant Search API";
const SOURCE_URL = "https://api.grants.gov/v1/api/search2";
const DETAIL_API = "https://api.grants.gov/v1/api/fetchOpportunity";
const DETAIL_MARKER = "GRANTSGOV_DETAIL_CAPTURED";
const DETAIL_PERMITTED_FIELDS = [
  "opportunity_number", "opportunity_title", "agency_name", "applicant_types",
  "applicant_eligibility", "funding_instruments", "funding_categories",
  "assistance_listing_numbers", "award_floor", "award_ceiling",
  "estimated_funding", "response_date", "synopsis_description"
] as const;

function txt(v: unknown): string {
  if (v == null) return "";
  if (Array.isArray(v)) return v.map(txt).filter(Boolean).join("; ");
  if (typeof v === "object") return Object.values(v as Record<string, unknown>).map(txt).filter(Boolean).join("; ");
  return String(v).trim();
}
function clean(v: unknown, max = 7000): string {
  return txt(v).replace(/<script[\s\S]*?<\/script>/gi, " ").replace(/<style[\s\S]*?<\/style>/gi, " ").replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}
function parseUsDate(v: unknown): string | null {
  const s = txt(v);
  const m = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  if (!m) return null;
  const month = Number(m[1]), day = Number(m[2]), year = Number(m[3]);
  const d = new Date(Date.UTC(year, month - 1, day));
  if (d.getUTCFullYear() !== year || d.getUTCMonth() !== month - 1 || d.getUTCDate() !== day) return null;
  return d.toISOString();
}
function parseDateTime(v: unknown): string | null {
  const s = txt(v);
  if (!s) return null;
  const ms = Date.parse(s);
  return Number.isFinite(ms) ? new Date(ms).toISOString() : null;
}
function money(v: unknown): number | null {
  const s = txt(v).replace(/[$,\s]/g, "");
  if (!s || /^(none|null|n\/a|na|not applicable)$/i.test(s)) return null;
  const n = Number(s);
  return Number.isFinite(n) && n >= 0 ? n : null;
}
type DetailFailureCode =
  | "invalid_id" | "timeout" | "network_error" | "http_error"
  | "invalid_json" | "invalid_payload" | "unknown_error";

class DetailFetchError extends Error {
  readonly code: DetailFailureCode;
  readonly httpStatus?: number;
  constructor(code: DetailFailureCode, httpStatus?: number) {
    super(code);
    this.name = "DetailFetchError";
    this.code = code;
    this.httpStatus = httpStatus;
  }
}

function safeErrorSummary(e: unknown): string {
  if (e instanceof DetailFetchError) {
    return e.httpStatus === undefined ? e.code : e.code + " (HTTP " + e.httpStatus + ")";
  }
  if (e instanceof Error && (e.name === "AbortError" || e.name === "TimeoutError")) return "timeout";
  return "unknown_error";
}
function permitsDetailFields(value: unknown): boolean {
  if (!Array.isArray(value)) return false;
  const permitted = new Set(value.filter((field): field is string => typeof field === "string"));
  return DETAIL_PERMITTED_FIELDS.every((field) => permitted.has(field));
}
async function fetchDetail(id: string) {
  let response: Response;
  try {
    response = await fetch(DETAIL_API, {
      method: "POST",
      headers: { "Accept": "application/json", "Content-Type": "application/json", "User-Agent": "VeloraGlobalDiscovery/1.0" },
      body: JSON.stringify({ opportunityId: Number(id) }),
      signal: AbortSignal.timeout(20000)
    });
  } catch (e) {
    if (e instanceof Error && (e.name === "AbortError" || e.name === "TimeoutError")) throw new DetailFetchError("timeout");
    throw new DetailFetchError("network_error");
  }
  if (!response.ok) throw new DetailFetchError("http_error", response.status);
  let payload: Record<string, unknown>;
  try {
    payload = await response.json() as Record<string, unknown>;
  } catch {
    throw new DetailFetchError("invalid_json");
  }
  if (Number(payload?.errorcode) !== 0 || !payload?.data || typeof payload.data !== "object" || Array.isArray(payload.data)) {
    throw new DetailFetchError("invalid_payload");
  }
  return payload.data as Record<string, unknown>;
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    const started = new Date().toISOString();
    const runKey = crypto.randomUUID();
    let runId: string | null = null;
    try {
      const { data: registry, error: registryError } = await db.from("sector_source_registry")
        .select("id,enabled,rights_status,health_status,permitted_fields")
        .eq("organization_id", ORG_ID)
        .eq("source_name", SOURCE)
        .eq("source_url", SOURCE_URL)
        .maybeSingle();
      if (registryError) throw registryError;
      if (!registry || registry.enabled !== true || registry.rights_status !== "open_data" || registry.health_status !== "healthy" || !permitsDetailFields(registry.permitted_fields)) {
        return Response.json({
          ok: false,
          importer: "Grants.gov detail enrichment",
          blocked: true,
          reason: "Source is not explicitly enabled, rights-approved and healthy in the source registry. No publisher request was made."
        }, { status: 409 });
      }

      const { data: run, error: runError } = await db.from("sector_source_runs").insert({
        organization_id: ORG_ID,
        source_registry_id: registry.id,
        source_name: SOURCE,
        importer_key: "grantsgov-details",
        trigger_type: "scheduled",
        status: "running",
        idempotency_key: runKey,
        attempt_number: 1,
        started_at: started,
        created_by: null
      }).select("id").single();
      if (runError) throw runError;
      runId = run.id;

      const { data: pending, error: pendingError } = await db.from("sector_opportunities")
        .select("id,source_record_id,evidence_excerpt,description,match_explanation")
        .eq("organization_id", ORG_ID)
        .eq("source_name", SOURCE)
        .not("source_record_id", "is", null)
        .not("evidence_excerpt", "ilike", "%" + DETAIL_MARKER + "%")
        .not("evidence_excerpt", "ilike", "%GRANTSGOV_DETAIL_ATTEMPTED_ERROR%")
        .order("created_at", { ascending: true })
        .limit(50);
      if (pendingError) throw pendingError;

      let enriched = 0;
      let errors = 0;
      const errorSamples: string[] = [];
      let cursor = 0;
      const concurrency = 4;
      const workers = Array.from({ length: concurrency }, async () => {
        while (cursor < (pending?.length ?? 0)) {
          const index = cursor++;
          const row = pending![index];
          try {
            const id = txt(row.source_record_id);
            if (!/^\d+$/.test(id)) throw new DetailFetchError("invalid_id");
            const detail = await fetchDetail(id);
            const synopsis = (detail.synopsis && typeof detail.synopsis === "object" ? detail.synopsis : {}) as Record<string, unknown>;
            const forecast = (detail.forecast && typeof detail.forecast === "object" ? detail.forecast : {}) as Record<string, unknown>;
            const isForecast = Object.keys(synopsis).length === 0 && Object.keys(forecast).length > 0;
            const info = Object.keys(synopsis).length ? synopsis : forecast;
            const applicants = clean(info.applicantTypes, 2000);
            const eligibilityText = clean(info.applicantEligibilityDesc || info.additionalInformationOnEligibility, 3000);
            const applicantEvidence = [
              applicants ? "Applicant types listed by Grants.gov: " + applicants : "",
              eligibilityText ? "Additional eligibility text: " + eligibilityText : ""
            ].filter(Boolean).join(" | ");
            const instruments = clean(info.fundingInstruments, 1000);
            const categories = clean(info.fundingActivityCategories, 1000);
            const alns = clean(detail.alns, 1000);
            const floor = money(info.awardFloor);
            const ceiling = money(info.awardCeiling);
            const estimatedFunding = money(info.estimatedFunding || info.estimatedTotalProgramFunding);
            const closeText = txt((row.match_explanation as Record<string, unknown> | null)?.source_close_date_text);
            const responseText = txt(info.responseDate || info.estApplicationResponseDate || info.estimatedSynopsisCloseDate);
            const exactClose = parseUsDate(closeText) || parseDateTime(info.responseDate) || null;
            const synopsisText = clean(info.synopsisDesc || info.description || info.estimatedSynopsisCloseDateExplanation, 7000);
            const detailLines = [
              DETAIL_MARKER + ": captured " + new Date().toISOString(),
              "Grants.gov opportunity ID: " + id,
              "Official opportunity number: " + txt(detail.opportunityNumber),
              "Official title: " + txt(detail.opportunityTitle),
              "Agency: " + txt(info.agencyName || detail.owningAgencyCode),
              applicantEvidence,
              instruments ? "Funding instruments: " + instruments : "",
              categories ? "Funding categories: " + categories : "",
              alns ? "Assistance Listing numbers: " + alns : "",
              floor !== null ? "Award floor (USD): " + floor : "",
              ceiling !== null ? "Award ceiling (USD): " + ceiling : "",
              estimatedFunding !== null ? "Estimated total programme funding (USD): " + estimatedFunding : "",
              "Source close-date text: " + (closeText || "not supplied"),
              "Source response-date text: " + (isForecast ? ((responseText || "not supplied") + " (forecast estimate only; not a confirmed deadline)") : (responseText || "not supplied")),
              "Record type: " + (isForecast ? "forecast" : "posted synopsis"),
              synopsisText ? "Official synopsis: " + synopsisText : "",
              "Eligibility is source evidence only; foreign applicant eligibility and current status have not been independently verified."
            ].filter(Boolean).join("\n").slice(0, 12000);
            const oldDescription = clean(row.description, 5000);
            const update: Record<string, unknown> = {
              description: (oldDescription + "\n\n" + detailLines).slice(0, 16000),
              eligibility_summary: (applicantEvidence || "Grants.gov detail endpoint returned no applicant eligibility text.") + " Foreign applicant eligibility and all conditions remain unverified; inspect the official notice.",
              evidence_excerpt: (clean(row.evidence_excerpt, 3000) + "\n\n" + detailLines).slice(0, 15000),
              evidence_captured_at: new Date().toISOString(),
              source_verified: false,
              eligibility_status: "unassessed",
              next_action: "Review the official Grants.gov notice and its attachments. Confirm applicant-country eligibility, deadline, registrations, match requirements, award conditions and required documents. No application has been submitted."
            };
            if (exactClose && !isForecast) update.deadline_at = exactClose;
            if (floor !== null || ceiling !== null || estimatedFunding !== null) {
              update.currency = "USD";
              if (floor !== null) update.estimated_value = ceiling ?? floor;
              else if (ceiling !== null) update.estimated_value = ceiling;
              else update.estimated_value = estimatedFunding;
            }
            const { error: updateError } = await db.from("sector_opportunities").update(update).eq("id", row.id).eq("source_verified", false);
            if (updateError) throw updateError;
            enriched++;
          } catch (e) {
            errors++;
            const message = safeErrorSummary(e);
            if (errorSamples.length < 5) errorSamples.push(message);
            const priorEvidence = clean(row.evidence_excerpt, 3000);
            await db.from("sector_opportunities").update({
              evidence_excerpt: (priorEvidence + "\\nGRANTSGOV_DETAIL_ATTEMPTED_ERROR: " + message).slice(0, 5000),
              evidence_captured_at: new Date().toISOString()
            }).eq("id", row.id).eq("source_verified", false);
          }
        }
      });
      await Promise.all(workers);

      const { count: remainingCount, error: remainingError } = await db.from("sector_opportunities")
        .select("id", { count: "exact", head: true })
        .eq("organization_id", ORG_ID)
        .eq("source_name", SOURCE)
        .not("source_record_id", "is", null)
        .not("evidence_excerpt", "ilike", "%" + DETAIL_MARKER + "%");
      if (remainingError) throw remainingError;
      const completed = new Date().toISOString();
      const total = pending?.length ?? 0;
      const status = errors === 0 ? "succeeded" : enriched > 0 ? "partial" : "failed";
      const { error: ledgerError } = await db.from("sector_source_runs").update({
        status,
        fetched_count: total,
        candidate_count: total,
        inserted_count: 0,
        duplicate_count: 0,
        rejected_count: 0,
        error_count: errors,
        error_summary: errorSamples.join(" | ").slice(0, 1500) || null,
        completed_at: completed,
        result_summary: {
          endpoint: "fetchOpportunity",
          attempted: total,
          enriched,
          errors,
          remaining_unenriched_count: remainingCount ?? null,
          concurrency,
          max_per_run: 50,
          source_verified: false,
          eligibility_verified: false
        }
      }).eq("id", runId);
      if (ledgerError) throw ledgerError;

      return Response.json({
        ok: errors === 0,
        importer: "Grants.gov detail enrichment",
        run_id: runId,
        attempted: total,
        enriched,
        errors,
        error_samples: errorSamples,
        note: "Details are source evidence only. No opportunity is marked source-verified, eligibility-verified or submitted."
      }, { status: errors > 0 && enriched === 0 ? 502 : 200 });
    } catch (e) {
      const message = safeErrorSummary(e);
      if (runId) await db.from("sector_source_runs").update({
        status: "failed",
        error_count: 1,
        error_summary: message.slice(0, 1000),
        completed_at: new Date().toISOString()
      }).eq("id", runId);
      return Response.json({ ok: false, error: message }, { status: 502 });
    }
  })
};
