import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed, recordScheduledSourcePreflightFailure } from "../_shared/source-rights-preflight.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE = "Grants.gov Applicant Search API";
const DETAIL_SOURCE = "Grants.gov Opportunity Detail API";
const DETAIL_API = "https://api.grants.gov/v1/api/fetchOpportunity";
const DETAIL_REQUIRED_FIELDS = [
  "opportunityNumber", "opportunityTitle", "owningAgencyCode", "alns",
  "synopsis.applicantTypes", "synopsis.applicantEligibilityDesc", "synopsis.additionalInformationOnEligibility",
  "synopsis.fundingInstruments", "synopsis.fundingActivityCategories", "synopsis.awardFloor", "synopsis.awardCeiling",
  "synopsis.estimatedFunding", "synopsis.estimatedTotalProgramFunding", "synopsis.responseDate",
  "synopsis.estApplicationResponseDate", "synopsis.estimatedSynopsisCloseDate", "synopsis.synopsisDesc",
  "synopsis.description", "synopsis.estimatedSynopsisCloseDateExplanation", "synopsis.agencyName",
  "forecast.applicantTypes", "forecast.applicantEligibilityDesc", "forecast.additionalInformationOnEligibility",
  "forecast.fundingInstruments", "forecast.fundingActivityCategories", "forecast.awardFloor", "forecast.awardCeiling",
  "forecast.estimatedFunding", "forecast.estimatedTotalProgramFunding", "forecast.responseDate",
  "forecast.estApplicationResponseDate", "forecast.estimatedSynopsisCloseDate", "forecast.synopsisDesc",
  "forecast.description", "forecast.estimatedSynopsisCloseDateExplanation", "forecast.agencyName"
];
const MAX_BATCH = 10;

function text(v: unknown): string {
  if (v == null) return "";
  if (Array.isArray(v)) return v.map(text).filter(Boolean).join("; ");
  if (typeof v === "object") return Object.values(v as Record<string, unknown>).map(text).filter(Boolean).join("; ");
  return String(v).trim();
}
function clean(v: unknown, max = 5000): string {
  return text(v).replace(/<script[\s\S]*?<\/script>/gi, " ").replace(/<style[\s\S]*?<\/style>/gi, " ").replace(/<[^>]+>/g, " ").replace(/&nbsp;/gi, " ").replace(/&amp;/gi, "&").replace(/\s+/g, " ").trim().slice(0, max);
}
function norm(v: unknown): string {
  return clean(v, 1000).toLowerCase().replace(/&ndash;|&#8211;/g, "-").replace(/&mdash;|&#8212;/g, "-").replace(/[^a-z0-9]+/g, " ").trim();
}
function opportunityNumber(excerpt: string): string {
  const m = excerpt.match(/Opportunity number:\s*([^\s|]+)/i);
  return m?.[1]?.trim() ?? "";
}
function synopsisData(data: Record<string, unknown>): Record<string, unknown> {
  const synopsis = data.synopsis && typeof data.synopsis === "object" ? data.synopsis as Record<string, unknown> : {};
  const forecast = data.forecast && typeof data.forecast === "object" ? data.forecast as Record<string, unknown> : {};
  return Object.keys(synopsis).length ? synopsis : forecast;
}
async function fetchDetail(id: string): Promise<Record<string, unknown>> {
  const response = await fetch(DETAIL_API, {
    method: "POST",
    headers: { "Accept": "application/json", "Content-Type": "application/json", "User-Agent": "VeloraGlobalDiscovery/1.0" },
    body: JSON.stringify({ opportunityId: Number(id) }),
    signal: AbortSignal.timeout(20000)
  });
  const raw = await response.text();
  if (!response.ok) throw new Error("Grants.gov HTTP " + response.status + ": " + raw.slice(0, 250));
  const payload = JSON.parse(raw);
  if (Number(payload?.errorcode) !== 0 || !payload?.data || typeof payload.data !== "object") {
    throw new Error("Grants.gov detail response invalid: " + raw.slice(0, 250));
  }
  return payload.data as Record<string, unknown>;
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    let body: Record<string, unknown> = {};
    try { body = await req.json(); } catch { /* defaults are dry-run */ }
    const dryRun = body.dry_run !== false;
    const batchSize = Math.max(1, Math.min(MAX_BATCH, Number(body.batch_size) || MAX_BATCH));
    const startedAt = new Date().toISOString();
    const { data: rows, error: queueError } = await db.rpc("get_grantsgov_eligibility_retry_batch", { p_limit: batchSize });
    if (queueError) return Response.json({ ok: false, error: "Retry queue query failed: " + queueError.message }, { status: 502 });
    if (!rows?.length) return Response.json({ ok: true, importer: "Grants.gov eligibility evidence retry", selected: 0, no_op: true });

    let registryId: string;
    try {
      registryId = await assertScheduledSourceAllowed(db, ORG_ID, DETAIL_SOURCE, DETAIL_API, DETAIL_REQUIRED_FIELDS);
    } catch (error) {
      const message = error instanceof Error ? error.message : text(error);
      await recordScheduledSourcePreflightFailure(db, ORG_ID, DETAIL_SOURCE, "grantsgov_eligibility_retry", DETAIL_API, DETAIL_REQUIRED_FIELDS, error);
      return Response.json({ ok: false, blocked: true, error: "Grants.gov detail enrichment is blocked by source permissions; no external request was made.", detail: message }, { status: 403 });
    }
    const { data: sourceRun, error: sourceRunError } = await db.from("sector_source_runs").insert({
      organization_id: ORG_ID, source_registry_id: registryId, source_name: DETAIL_SOURCE,
      importer_key: "grantsgov_eligibility_retry", trigger_type: "scheduled", status: "running",
      idempotency_key: crypto.randomUUID(), attempt_number: 1, started_at: startedAt, created_by: null
    }).select("id").single();
    if (sourceRunError) return Response.json({ ok: false, error: "Source run could not be recorded: " + sourceRunError.message }, { status: 502 });
    const runId = sourceRun.id;

    const results: Array<Record<string, unknown>> = [];
    let saved = 0, errors = 0, identityMismatches = 0, textFound = 0, fetched = 0;
    for (const row of (rows ?? []) as Array<Record<string, unknown>>) {
      const id = text(row.source_record_id);
      const expectedNumber = opportunityNumber(text(row.evidence_excerpt));
      const expectedTitle = text(row.title);
      try {
        if (!/^\d+$/.test(id) || !expectedNumber || !expectedTitle) throw new Error("Missing or invalid source ID, opportunity number, or stored title.");
        fetched++;
        const detail = await fetchDetail(id);
        const officialId = text(detail.opportunityId ?? detail.id);
        const officialNumber = text(detail.opportunityNumber);
        const officialTitle = text(detail.opportunityTitle);
        const identityMatch = officialId === id && officialNumber.toLowerCase() === expectedNumber.toLowerCase() && norm(officialTitle) === norm(expectedTitle);
        if (!identityMatch) {
          identityMismatches++;
          const attempt = {
            checked_at: new Date().toISOString(),
            endpoint: DETAIL_API,
            outcome: "identity_mismatch",
            expected: { id, number: expectedNumber, title: expectedTitle },
            returned: { id: officialId, number: officialNumber, title: officialTitle },
            original_response_identity_fields: { opportunityId: detail.opportunityId ?? detail.id ?? null, opportunityNumber: detail.opportunityNumber ?? null, opportunityTitle: detail.opportunityTitle ?? null }
          };
          if (!dryRun) {
            const nextExplanation = { ...(row.match_explanation as Record<string, unknown> ?? {}), eligibility_retry: attempt };
            const { error } = await db.from("sector_opportunities").update({ match_explanation: nextExplanation, evidence_captured_at: new Date().toISOString() }).eq("id", row.id).eq("organization_id", ORG_ID).eq("source_name", SOURCE);
            if (error) throw error;
            saved++;
          }
          results.push({ id, outcome: "identity_mismatch", evidence_saved: !dryRun });
          continue;
        }
        const info = synopsisData(detail);
        const applicantTypes = clean(info.applicantTypes, 2500);
        const eligibilityText = clean(info.applicantEligibilityDesc || info.additionalInformationOnEligibility, 5000);
        const hasText = Boolean(applicantTypes || eligibilityText);
        if (hasText) textFound++;
        const checkedAt = new Date().toISOString();
        const attempt = {
          checked_at: checkedAt,
          endpoint: DETAIL_API,
          outcome: hasText ? "official_eligibility_text_recovered" : "official_response_contains_no_eligibility_text",
          identity_match: true,
          opportunity_id: id,
          opportunity_number: officialNumber,
          opportunity_title: officialTitle,
          applicant_types: applicantTypes || null,
          applicant_eligibility_text: eligibilityText || null,
          original_response_fields: {
            applicantTypes: info.applicantTypes ?? null,
            applicantEligibilityDesc: info.applicantEligibilityDesc ?? null,
            additionalInformationOnEligibility: info.additionalInformationOnEligibility ?? null,
            synopsisPresent: Boolean(detail.synopsis),
            forecastPresent: Boolean(detail.forecast)
          }
        };
        if (!dryRun) {
          const prior = clean(row.evidence_excerpt, 12000);
          const evidenceLines = [
            "GRANTSGOV_ELIGIBILITY_RETRY: " + checkedAt,
            "Exact identity match: Grants.gov ID, opportunity number and title matched.",
            applicantTypes ? "Applicant types (official retry): " + applicantTypes : "Applicant types (official retry): not supplied",
            eligibilityText ? "Applicant eligibility text (official retry): " + eligibilityText : "Applicant eligibility text (official retry): not supplied",
            "Eligibility remains unassessed; foreign applicant eligibility is not inferred from applicant taxonomy."
          ].join("\\n");
          const nextExplanation = { ...(row.match_explanation as Record<string, unknown> ?? {}), eligibility_retry: attempt };
          const update: Record<string, unknown> = {
            match_explanation: nextExplanation,
            evidence_excerpt: (prior + "\\n\\n" + evidenceLines).slice(0, 24000),
            evidence_captured_at: checkedAt,
            eligibility_status: "unassessed"
          };
          if (hasText) {
            update.eligibility_summary = [
              applicantTypes ? "Applicant types listed by Grants.gov: " + applicantTypes : "",
              eligibilityText ? "Additional eligibility text: " + eligibilityText : "",
              "Foreign applicant eligibility and all conditions remain unverified; inspect the official notice."
            ].filter(Boolean).join(" | ");
          }
          const { error } = await db.from("sector_opportunities").update(update).eq("id", row.id).eq("organization_id", ORG_ID).eq("source_name", SOURCE).eq("eligibility_status", "unassessed");
          if (error) throw error;
          saved++;
        }
        results.push({ id, outcome: attempt.outcome, text_found: hasText, evidence_saved: !dryRun });
      } catch (e) {
        errors++;
        results.push({ id, outcome: "retry_error", error: e instanceof Error ? e.message.slice(0, 250) : text(e) });
      }
    }
    const completedAt = new Date().toISOString();
    const runUpdate = await db.from("sector_source_runs").update({
      status: errors === 0 ? "succeeded" : "failed",
      fetched_count: fetched,
      candidate_count: rows.length,
      inserted_count: saved,
      duplicate_count: 0,
      rejected_count: identityMismatches,
      error_count: errors,
      error_summary: errors > 0 ? "One or more Grants.gov eligibility evidence retries failed." : null,
      completed_at: completedAt,
      result_summary: { dry_run: dryRun, selected: rows.length, fetched, text_found: textFound, identity_mismatches: identityMismatches, evidence_rows_saved: saved, errors }
    }).eq("id", runId);
    if (runUpdate.error) return Response.json({ ok: false, error: "Source run completion failed: " + runUpdate.error.message, run_id: runId }, { status: 502 });
    return Response.json({
      ok: errors === 0,
      importer: "Grants.gov eligibility evidence retry",
      started_at: startedAt,
      run_id: runId,
      dry_run: dryRun,
      batch_size: batchSize,
      selected: rows?.length ?? 0,
      text_found: textFound,
      identity_mismatches: identityMismatches,
      errors,
      evidence_rows_saved: saved,
      results,
      note: "This worker only captures official eligibility evidence. It does not decide applicant eligibility, alter current-status verification, or submit applications."
    });
  })
};