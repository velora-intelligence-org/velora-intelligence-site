import { withSupabase } from "npm:@supabase/server@1";
import { verifyOneGrantsGovSourceRecord } from "../_shared/grantsgov-readonly-api-adapter.ts";
import {
  buildGrantsGovCurrentStatusPatch,
  shouldRefreshGrantsGovCurrentStatus,
  type GrantsGovCurrentStatusRow,
} from "../_shared/grantsgov-current-status-persistence.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE = "Grants.gov Applicant Search API";
const SOURCE_URL = "https://api.grants.gov/v1/api/search2";
const SOURCE_TERMS_URL = "https://www.grants.gov/api/terms-conditions";
const MAX_RECORDS = 3;
const MAX_CANDIDATES = 30;
const REQUIRED_FIELDS = ["id", "number", "title", "oppStatus", "openDate", "closeDate"];

function isRecord(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

function json(body: unknown, status = 200) {
  return Response.json(body, { status, headers: { "cache-control": "no-store" } });
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return json({ error: "POST required." }, 405);
    const db = ctx.supabaseAdmin;

    let parsed: unknown = {};
    try { parsed = await req.json(); } catch { /* safe defaults: dry-run, three rows */ }
    const body = isRecord(parsed) ? parsed : {};
    const commit = body.commit === true;
    const requestedLimit = Number(body.limit ?? MAX_RECORDS);
    const limit = Math.max(1, Math.min(MAX_RECORDS,
      Number.isFinite(requestedLimit) ? Math.floor(requestedLimit) : MAX_RECORDS));

    // No publisher request is made until the exact source and field permissions pass.
    const { data: permission, error: permissionError } = await db
      .from("sector_source_registry")
      .select("enabled,rights_status,health_status,access_mode,permitted_fields,terms_url")
      .eq("organization_id", ORG_ID)
      .eq("source_name", SOURCE)
      .eq("source_url", SOURCE_URL)
      .maybeSingle();

    if (permissionError) {
      return json({ ok: false, error: "Grants.gov permission preflight failed; no publisher request was made." }, 503);
    }
    if (permission?.enabled !== true ||
        permission?.rights_status !== "open_data" ||
        permission?.health_status !== "healthy" ||
        permission?.access_mode !== "public_no_key" ||
        permission?.terms_url !== SOURCE_TERMS_URL) {
      return json({
        ok: true, skipped: true,
        reason: "Grants.gov must be enabled, healthy, open-data and public-no-key before verification.",
        publisher_requests: 0, database_writes: false,
      }, 409);
    }
    const permitted = Array.isArray(permission.permitted_fields)
      ? permission.permitted_fields.filter((field: unknown): field is string => typeof field === "string")
      : [];
    const missingFields = REQUIRED_FIELDS.filter(field => !permitted.includes(field));
    if (missingFields.length) {
      return json({
        ok: true, skipped: true,
        reason: "The source registry does not permit every field required for exact status verification.",
        missing_permitted_fields: missingFields,
        publisher_requests: 0, database_writes: false,
      }, 409);
    }

    const now = new Date();
    const staleBefore = new Date(now.getTime() - 24 * 60 * 60 * 1000).toISOString();
    const nowIso = now.toISOString();
    const { data: rows, error: readError } = await db
      .from("sector_opportunities")
      .select("id,source_record_id,title,source_verified,current_status_verification,current_status_checked_at,match_explanation")
      .eq("organization_id", ORG_ID)
      .eq("source_name", SOURCE)
      .not("source_record_id", "is", null)
      .or("current_status_checked_at.is.null,current_status_checked_at.lte." + staleBefore + ",current_status_checked_at.gt." + nowIso)
      .order("updated_at", { ascending: true })
      .limit(MAX_CANDIDATES);

    if (readError) return json({ ok: false, error: "Grants.gov candidate read failed." }, 500);

    const candidates = (rows ?? [])
      .filter((row: GrantsGovCurrentStatusRow) => shouldRefreshGrantsGovCurrentStatus(row, now.getTime()))
      .slice(0, limit);

    const outcomes: Record<string, unknown>[] = [];
    let writeFailures = 0;
    let conflicts = 0;

    // Sequential bounded requests avoid unbounded concurrency against the public API.
    for (const row of candidates as GrantsGovCurrentStatusRow[]) {
      const verification = await verifyOneGrantsGovSourceRecord({
        id: String(row.source_record_id ?? ""),
        title: String(row.title ?? ""),
      });
      const attemptedAt = new Date().toISOString();
      const patch = buildGrantsGovCurrentStatusPatch(row, verification, attemptedAt);
      const outcome = String(patch.current_status_verification);

      if (commit) {
        let update = db.from("sector_opportunities")
          .update(patch)
          .eq("id", row.id)
          .eq("organization_id", ORG_ID)
          .eq("source_name", SOURCE);

        if (row.source_verified === null) update = update.is("source_verified", null);
        else update = update.eq("source_verified", row.source_verified);

        if (row.current_status_verification === null) update = update.is("current_status_verification", null);
        else update = update.eq("current_status_verification", row.current_status_verification);

        if (row.current_status_checked_at === null) update = update.is("current_status_checked_at", null);
        else update = update.eq("current_status_checked_at", row.current_status_checked_at);

        const { data: saved, error: writeError } = await update.select("id");
        if (writeError) {
          writeFailures++;
          outcomes.push({ id: row.id, outcome, persisted: false, error: "Status evidence could not be saved." });
          continue;
        }
        if (!saved?.length) {
          conflicts++;
          outcomes.push({ id: row.id, outcome, persisted: false, conflict: true });
          continue;
        }
      }

      outcomes.push({
        id: row.id,
        outcome,
        source_verified_after_check: patch.source_verified,
        persisted: commit,
        reason: verification.ok ? verification.result.reason : verification.reason,
        source_status: verification.ok ? verification.result.sourceStatus : null,
        source_revision: verification.ok ? verification.result.sourceRevision : null,
      });
    }

    return json({
      ok: writeFailures === 0,
      verifier: "Grants.gov current-status persistence worker",
      mode: commit ? "persist_conclusive_evidence_and_inconclusive_attempts" : "read_only_dry_run",
      commit,
      limit,
      candidates_found: candidates.length,
      verified_open: outcomes.filter(item => item.outcome === "verified_open").length,
      verified_not_open: outcomes.filter(item => item.outcome === "verified_not_open").length,
      unverified: outcomes.filter(item => item.outcome === "unverified").length,
      write_failures: writeFailures,
      compare_and_swap_conflicts: conflicts,
      outcomes,
      safety: {
        maximumRecords: MAX_RECORDS,
        requestsAreSequential: true,
        onlyExactGrantsGovIdentityCanSetSourceVerified: true,
        onlyConclusiveEvidenceRefreshesCurrentStatusTimestamp: true,
        deadlineAndEligibilityChanges: false,
        queueAndSubmissionChanges: false,
        schedulesChanged: false,
        attributionRequired: true,
      },
      note: "Dry-run is the default. This worker does not submit applications, change deadlines or eligibility, or directly release preparation jobs. The existing freshness-gated requeue job remains the only queue-release path.",
    });
  }),
};
