import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed, recordScheduledSourcePreflightFailure } from "../_shared/source-rights-preflight.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE = "Grants.gov Applicant Search API";
const API = "https://api.grants.gov/v1/api/search2";
const REQUIRED_FIELDS = ["opportunity_id", "number", "title", "oppStatus", "open_date", "close_date"];
const MAX_BATCH = 10;

function text(v: unknown): string {
  return v == null ? "" : String(v).trim();
}
function normalize(v: unknown): string {
  return text(v).toLowerCase().replace(/&amp;/g, "&").replace(/\s+/g, " ").trim();
}
function parseUsDate(v: unknown): string | null {
  const s = text(v);
  const m = s.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/);
  if (!m) return null;
  const month = Number(m[1]), day = Number(m[2]), year = Number(m[3]);
  const d = new Date(Date.UTC(year, month - 1, day));
  if (d.getUTCFullYear() !== year || d.getUTCMonth() !== month - 1 || d.getUTCDate() !== day) return null;
  return d.toISOString().slice(0, 10);
}
function extractOpportunityNumber(evidence: unknown): string {
  const s = text(evidence);
  const patterns = [
    /Official opportunity number:\s*([^|\n\\]+)/i,
    /Opportunity number:\s*([^|\n\\]+)/i
  ];
  for (const pattern of patterns) {
    const m = s.match(pattern);
    if (m?.[1]) return m[1].trim();
  }
  return "";
}
function errText(e: unknown): string {
  return e instanceof Error ? e.message : text(e) || "Unknown error";
}
async function searchByNumber(number: string) {
  const response = await fetch(API, {
    method: "POST",
    headers: { "Accept": "application/json", "Content-Type": "application/json", "User-Agent": "VeloraGrantsGovStatusReconciler/1.0" },
    body: JSON.stringify({
      rows: 20,
      startRecordNum: 0,
      oppNum: number,
      oppStatuses: "posted|closed|archived|forecasted",
      searchOnly: false
    }),
    signal: AbortSignal.timeout(20000)
  });
  const raw = await response.text();
  if (!response.ok) throw new Error("Grants.gov HTTP " + response.status + ": " + raw.slice(0, 300));
  const payload = JSON.parse(raw);
  if (Number(payload?.errorcode) !== 0 || !Array.isArray(payload?.data?.oppHits)) {
    throw new Error("Unexpected Grants.gov search2 response: " + raw.slice(0, 500));
  }
  return { hits: payload.data.oppHits as Record<string, unknown>[], raw: payload };
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    const startedAt = new Date().toISOString();
    let body: Record<string, unknown> = {};
    try { body = await req.json(); } catch { /* empty body uses safe defaults */ }
    const dryRun = body.dry_run !== false;
    const requestedBatch = Number(body.batch_size ?? MAX_BATCH);
    const batchSize = Math.max(1, Math.min(MAX_BATCH, Number.isFinite(requestedBatch) ? Math.floor(requestedBatch) : MAX_BATCH));

    const { data: records, error: readError } = await db.from("sector_opportunities")
      .select("id,source_record_id,title,deadline_at,evidence_excerpt,match_explanation,current_status_verification,current_status_checked_at")
      .eq("organization_id", ORG_ID)
      .eq("source_name", SOURCE)
      .eq("current_status_verification", "unverified")
      .is("current_status_checked_at", null)
      .order("created_at", { ascending: true })
      .limit(batchSize);
    if (readError) return Response.json({ ok: false, error: readError.message }, { status: 500 });
    if (!records?.length) return Response.json({ ok: true, reconciler: "Grants.gov status reconciler", selected: 0, no_op: true });

    let registryId: string;
    try {
      registryId = await assertScheduledSourceAllowed(db, ORG_ID, SOURCE, API, REQUIRED_FIELDS);
    } catch (error) {
      const message = errText(error);
      await recordScheduledSourcePreflightFailure(db, ORG_ID, SOURCE, "grantsgov_status_reconciler", API, REQUIRED_FIELDS, error);
      return Response.json({ ok: false, blocked: true, error: "Grants.gov status reconciliation is blocked by source permissions; no external request was made.", detail: message }, { status: 403 });
    }

    const { data: sourceRun, error: sourceRunError } = await db.from("sector_source_runs").insert({
      organization_id: ORG_ID, source_registry_id: registryId, source_name: SOURCE,
      importer_key: "grantsgov_status_reconciler", trigger_type: "scheduled", status: "running",
      idempotency_key: crypto.randomUUID(), attempt_number: 1, started_at: startedAt, created_by: null
    }).select("id").single();
    if (sourceRunError) return Response.json({ ok: false, error: "Source run could not be recorded: " + sourceRunError.message }, { status: 502 });
    const runId = sourceRun.id;

    const outcomes: Record<string, unknown>[] = [];
    let requestErrors = 0;
    const processRecord = async (record: any) => {
      const checkedAt = new Date().toISOString();
      const opportunityId = text(record.source_record_id);
      const opportunityNumber = extractOpportunityNumber(record.evidence_excerpt);
      let verification = "unverified";
      let reason = "";
      let matched: Record<string, unknown> | null = null;
      let officialOpenDate: string | null = null;
      let officialCloseDate: string | null = null;
      let sourceStatus = "";
      let evidence: Record<string, unknown> = {
        checked_at: checkedAt,
        source: API,
        method: "search2_exact_id_and_opportunity_number",
        outcome: "unverified"
      };

      try {
        if (!/^\d+$/.test(opportunityId) || !opportunityNumber) {
          throw new Error("Missing or invalid numeric Grants.gov ID or official opportunity number.");
        }
        const result = await searchByNumber(opportunityNumber);
        const candidates = result.hits.filter((hit) =>
          text(hit.id) === opportunityId &&
          normalize(hit.number) === normalize(opportunityNumber)
        );
        if (candidates.length !== 1) {
          reason = candidates.length === 0 ? "No exact ID + opportunity-number match." : "Multiple exact ID + opportunity-number matches.";
        } else {
          matched = candidates[0];
          const titleMatches = normalize(matched.title) === normalize(record.title);
          sourceStatus = text(matched.oppStatus).toLowerCase();
          officialOpenDate = parseUsDate(matched.openDate);
          officialCloseDate = parseUsDate(matched.closeDate);
          const today = new Date().toISOString().slice(0, 10);
          const storedDeadline = record.deadline_at ? new Date(record.deadline_at as string).toISOString().slice(0, 10) : null;
          const datesComparable = officialOpenDate !== null && officialCloseDate !== null;
          const datesInRange = officialOpenDate !== null && officialCloseDate !== null
            && officialOpenDate <= today && officialCloseDate >= today;
          const dateOrderValid = officialOpenDate !== null && officialCloseDate !== null
            && officialOpenDate <= officialCloseDate;

          if (!titleMatches) reason = "Exact ID and number found, but title mismatch.";
          else if (sourceStatus === "forecasted") reason = "Official status is forecasted; forecasts remain unverified.";
          else if (sourceStatus === "posted" && datesInRange && dateOrderValid) verification = "verified_open";
          else if ((sourceStatus === "closed" || sourceStatus === "archived") && titleMatches) verification = "verified_not_open";
          else if (sourceStatus === "posted" && officialOpenDate !== null && officialCloseDate !== null && dateOrderValid && officialCloseDate < today) verification = "verified_not_open";
          else if (sourceStatus === "posted" && officialOpenDate !== null && officialCloseDate !== null && dateOrderValid && officialOpenDate > today) reason = "Official posting is not yet within its opening window; retained as unverified.";
          else reason = "Status or official date evidence is incomplete or ambiguous.";

          evidence = {
            ...evidence,
            outcome: verification,
            reason: reason || null,
            matched_id: text(matched.id),
            matched_opportunity_number: text(matched.number),
            matched_title: text(matched.title),
            title_match: titleMatches,
            source_status: sourceStatus,
            official_open_date_text: text(matched.openDate),
            official_close_date_text: text(matched.closeDate),
            official_open_date: officialOpenDate,
            official_close_date: officialCloseDate,
            stored_deadline_at: record.deadline_at,
            stored_deadline_date: storedDeadline,
            deadline_matches_official_close_date: storedDeadline && officialCloseDate ? storedDeadline === officialCloseDate : null,
            original_search2_hit: matched
          };
        }
      } catch (e) {
        requestErrors++;
        reason = errText(e).slice(0, 1000);
        evidence = { ...evidence, outcome: "unverified", error: reason };
      }

      evidence = { ...evidence, reason: reason || null };
      const prior = record.match_explanation && typeof record.match_explanation === "object"
        ? record.match_explanation as Record<string, unknown> : {};
      const nextExplanation = {
        ...prior,
        grantsgov_status_reconciliation: evidence
      };
      if (!dryRun) {
        const { error: updateError } = await db.from("sector_opportunities").update({
          current_status_verification: verification,
          // Only conclusive official outcomes are authoritative checks. Transient, identity,
          // title, forecast, and ambiguous outcomes remain eligible for a later retry.
          current_status_checked_at: verification === "unverified" ? null : checkedAt,
          match_explanation: nextExplanation,
          updated_at: checkedAt
        }).eq("id", record.id).eq("organization_id", ORG_ID)
          .eq("current_status_verification", "unverified");
        if (updateError) {
          outcomes.push({ id: record.id, outcome: "write_failed", error: updateError.message });
          return;
        }
      }
      outcomes.push({
        id: record.id,
        opportunity_id: opportunityId,
        opportunity_number: opportunityNumber || null,
        outcome: verification,
        reason: reason || null,
        official_open_date: officialOpenDate,
        official_close_date: officialCloseDate,
        stored_deadline_at: record.deadline_at,
        matched_title: matched ? text(matched.title) : null,
        title_match: matched ? normalize(matched.title) === normalize(record.title) : null,
        source_status: matched ? text(matched.oppStatus) : null,
        exact_id_number_match: !!matched,
        deadline_matches_official_close_date: matched && record.deadline_at && officialCloseDate
          ? new Date(record.deadline_at as string).toISOString().slice(0, 10) === officialCloseDate : null,
        evidence_recorded: !dryRun
      });
    };
    const batch = records ?? [];
    for (let offset = 0; offset < batch.length; offset += 5) {
      await Promise.all(batch.slice(offset, offset + 5).map(processRecord));
    }

    const writeFailures = outcomes.filter((x) => x.outcome === "write_failed").length;
    const completedAt = new Date().toISOString();
    const runUpdate = await db.from("sector_source_runs").update({
      status: writeFailures === 0 && requestErrors === 0 ? "succeeded" : "failed",
      fetched_count: outcomes.length,
      candidate_count: records.length,
      inserted_count: 0,
      duplicate_count: 0,
      rejected_count: 0,
      error_count: writeFailures + requestErrors,
      error_summary: writeFailures + requestErrors > 0 ? "One or more status checks or evidence writes failed." : null,
      completed_at: completedAt,
      result_summary: { dry_run: dryRun, selected: records.length, verified_open: outcomes.filter((x) => x.outcome === "verified_open").length,
        verified_not_open: outcomes.filter((x) => x.outcome === "verified_not_open").length,
        unverified: outcomes.filter((x) => x.outcome === "unverified").length, write_failures: writeFailures, request_errors: requestErrors }
    }).eq("id", runId);
    if (runUpdate.error) return Response.json({ ok: false, error: "Source run completion failed: " + runUpdate.error.message, run_id: runId }, { status: 502 });
    return Response.json({
      ok: writeFailures === 0 && requestErrors === 0,
      reconciler: "Grants.gov status reconciler",
      dry_run: dryRun,
      batch_size: batchSize,
      selected: records?.length ?? 0,
      verified_open: outcomes.filter((x) => x.outcome === "verified_open").length,
      verified_not_open: outcomes.filter((x) => x.outcome === "verified_not_open").length,
      unverified: outcomes.filter((x) => x.outcome === "unverified").length,
      write_failures: writeFailures,
      request_errors: requestErrors,
      started_at: startedAt,
      run_id: runId,
      outcomes
    });
  })
};