import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE = "Grants.gov Applicant Search API";
const DETAIL_SOURCE = "Grants.gov Opportunity Detail API";
const DETAIL_API = "https://api.grants.gov/v1/api/fetchOpportunity";
const DETAIL_REQUIRED_FIELDS = [
  "opportunityNumber", "opportunityTitle", "owningAgencyCode", "alns",
  "synopsis.applicantTypes", "synopsis.applicantEligibilityDesc",
  "synopsis.additionalInformationOnEligibility", "synopsis.fundingInstruments",
  "synopsis.fundingActivityCategories", "synopsis.awardFloor", "synopsis.awardCeiling",
  "synopsis.estimatedFunding", "synopsis.estimatedTotalProgramFunding", "synopsis.responseDate",
  "synopsis.estApplicationResponseDate", "synopsis.estimatedSynopsisCloseDate",
  "synopsis.synopsisDesc", "synopsis.description", "synopsis.estimatedSynopsisCloseDateExplanation",
  "synopsis.agencyName",
  "forecast.applicantTypes", "forecast.applicantEligibilityDesc",
  "forecast.additionalInformationOnEligibility", "forecast.fundingInstruments",
  "forecast.fundingActivityCategories", "forecast.awardFloor", "forecast.awardCeiling",
  "forecast.estimatedFunding", "forecast.estimatedTotalProgramFunding", "forecast.responseDate",
  "forecast.estApplicationResponseDate", "forecast.estimatedSynopsisCloseDate",
  "forecast.synopsisDesc", "forecast.description", "forecast.estimatedSynopsisCloseDateExplanation",
  "forecast.agencyName"
] as const;
const DETAIL_MARKER = "GRANTSGOV_DETAIL_CAPTURED";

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
function errorText(e: unknown): string {
  return e instanceof Error ? e.message : txt(e) || "Unknown detail enrichment error";
}
async function fetchDetail(id: string) {
  const response = await fetch(DETAIL_API, {
    method: "POST",
    headers: { "Accept": "application/json", "Content-Type": "application/json", "User-Agent": "VeloraGlobalDiscovery/1.0" },
    body: JSON.stringify({ opportunityId: Number(id) }),
    signal: AbortSignal.timeout(20000)
  });
  const raw = await response.text();
  if (!response.ok) throw new Error("Grants.gov detail HTTP " + response.status + ": " + raw.slice(0, 250));
  const payload = JSON.parse(raw);
  if (Number(payload?.errorcode) !== 0 || !payload?.data) throw new Error("Grants.gov detail response invalid for " + id + ": " + raw.slice(0, 250));
  return payload.data as Record<string, unknown>;
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    const started = new Date().toISOString();
    const runKey = crypto.randomUUID();
    let runId: string | null = null;
    let leaseLost = false;
    let fatalWorkerError: unknown = null;
    let total = 0;
    let enriched = 0;
    let errors = 0;
    const errorSamples: string[] = [];
    const assertLease = async () => {
      if (fatalWorkerError) throw fatalWorkerError;
      if (leaseLost || !runId) throw new Error("Grants.gov detail importer no longer owns its source run.");
      const { data, error } = await db.rpc("velora_heartbeat_source_run", { p_run_id: runId, p_lease_token: runKey });
      if (error || data !== true) {
        leaseLost = true;
        throw new Error("Grants.gov detail importer lost ownership of its source run.");
      }
    };
    try {
      const registryId = await assertScheduledSourceAllowed(db, ORG_ID, DETAIL_SOURCE, DETAIL_API, [...DETAIL_REQUIRED_FIELDS]);

      const { data: run, error: runError } = await db.from("sector_source_runs").insert({
        organization_id: ORG_ID,
        source_registry_id: registryId,
        source_name: DETAIL_SOURCE,
        importer_key: "grantsgov-details",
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
      await assertLease();
      total = pending?.length ?? 0;
      let cursor = 0;
      const concurrency = 4;
      const workers = Array.from({ length: concurrency }, async () => {
        while (!fatalWorkerError && cursor < (pending?.length ?? 0)) {
          const index = cursor++;
          const row = pending![index];
          try {
            await assertLease();
            const id = txt(row.source_record_id);
            if (!/^\\d+$/.test(id)) throw new Error("Invalid Grants.gov opportunity ID");
            const detail = await fetchDetail(id);
            await assertLease();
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
            ].filter(Boolean).join("\\n").slice(0, 12000);
            const oldDescription = clean(row.description, 5000);
            const update: Record<string, unknown> = {
              description: (oldDescription + "\\n\\n" + detailLines).slice(0, 16000),
              eligibility_summary: (applicantEvidence || "Grants.gov detail endpoint returned no applicant eligibility text.") + " Foreign applicant eligibility and all conditions remain unverified; inspect the official notice.",
              evidence_excerpt: (clean(row.evidence_excerpt, 3000) + "\\n\\n" + detailLines).slice(0, 15000),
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
            await assertLease();
            const { error: updateError } = await db.from("sector_opportunities").update(update).eq("id", row.id).eq("source_verified", false);
            if (updateError) throw updateError;
            enriched++;
          } catch (e) {
            if (leaseLost || fatalWorkerError) throw e;
            errors++;
            const message = errorText(e).slice(0, 300);
            if (errorSamples.length < 5) errorSamples.push(txt(row.source_record_id) + ": " + message);
            const priorEvidence = clean(row.evidence_excerpt, 3000);
            await assertLease();
            const { error: markerError } = await db.from("sector_opportunities").update({
              evidence_excerpt: (priorEvidence + "\\\\nGRANTSGOV_DETAIL_ATTEMPTED_ERROR: " + message).slice(0, 5000),
              evidence_captured_at: new Date().toISOString()
            }).eq("id", row.id).eq("source_verified", false);
            if (markerError) {
              fatalWorkerError = markerError;
              throw markerError;
            }
          }
        }
      });
      const workerResults = await Promise.allSettled(workers);
      const rejectedWorker = workerResults.find((result) => result.status === "rejected");
      if (rejectedWorker?.status === "rejected") {
        fatalWorkerError = fatalWorkerError ?? rejectedWorker.reason;
        throw fatalWorkerError;
      }
      await assertLease();
            const id = txt(row.source_record_id);
            if (!/^\d+$/.test(id)) throw new Error("Invalid Grants.gov opportunity ID");
            const detail = await fetchDetail(id);
            await assertLease();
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
            await assertLease();
            const { error: updateError } = await db.from("sector_opportunities").update(update).eq("id", row.id).eq("source_verified", false);
            if (updateError) throw updateError;
            enriched++;
          } catch (e) {
            if (leaseLost) throw e;
            errors++;
            const message = errorText(e).slice(0, 300);
            if (errorSamples.length < 5) errorSamples.push(txt(row.source_record_id) + ": " + message);
            const priorEvidence = clean(row.evidence_excerpt, 3000);
            await assertLease();
            const { error: markerError } = await db.from("sector_opportunities").update({
              evidence_excerpt: (priorEvidence + "\\nGRANTSGOV_DETAIL_ATTEMPTED_ERROR: " + message).slice(0, 5000),
              evidence_captured_at: new Date().toISOString()
            }).eq("id", row.id).eq("source_verified", false);
            if (markerError) throw markerError;
          }
        }
      });
      await Promise.all(workers);
      await assertLease();

      const { count: remainingCount, error: remainingError } = await db.from("sector_opportunities")
        .select("id", { count: "exact", head: true })
        .eq("organization_id", ORG_ID)
        .eq("source_name", SOURCE)
        .not("source_record_id", "is", null)
        .not("evidence_excerpt", "ilike", "%" + DETAIL_MARKER + "%");
      if (remainingError) throw remainingError;
      await assertLease();
      const completed = new Date().toISOString();
      const status = errors === 0 ? "succeeded" : enriched > 0 ? "partial" : "failed";
      const { data: finalized, error: ledgerError } = await db.rpc("velora_finalize_source_run", {
        p_run_id: runId,
        p_lease_token: runKey,
        p_status: status,
        p_fetched_count: total,
        p_candidate_count: total,
        p_inserted_count: 0,
        p_duplicate_count: 0,
        p_rejected_count: 0,
        p_error_count: errors,
        p_error_summary: errorSamples.join(" | ").slice(0, 1500) || null,
        p_next_retry_at: null,
        p_result_summary: {
          endpoint: "fetchOpportunity", attempted: total, enriched, errors,
          remaining_unenriched_count: remainingCount ?? null, concurrency, max_per_run: 50,
          source_verified: false, eligibility_verified: false
        }
      });
      if (ledgerError) throw ledgerError;
      if (finalized !== true) throw new Error("Grants.gov detail importer lost ownership before finalization.");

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
      const message = errorText(e);
      if (runId) {
        const { error: finalizeError } = await db.rpc("velora_finalize_source_run", {
          p_run_id: runId, p_lease_token: runKey, p_status: "failed",
          p_fetched_count: total, p_candidate_count: total, p_inserted_count: 0,
          p_duplicate_count: 0, p_rejected_count: 0, p_error_count: Math.max(1, errors),
          p_error_summary: message.slice(0, 1000), p_next_retry_at: null,
          p_result_summary: { partial: true, attempted: total, enriched, errors }
        });
        if (finalizeError) console.error("Grants.gov detail source-run finalization failed:", finalizeError.message);
      }
      return Response.json({ ok: false, error: message }, { status: 502 });
    }
  })
};
