import { withSupabase } from "npm:@supabase/server@1";
import { verifyOneGrantsGovSourceRecord } from "../_shared/grantsgov-readonly-api-adapter.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const SOURCE = "Grants.gov Applicant Search API";
const SOURCE_URL = "https://api.grants.gov/v1/api/search2";
const MAX_RECORDS = 3;

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });

    const db = ctx.supabaseAdmin;
    const { data: permission, error: permissionError } = await db
      .from("sector_source_registry")
      .select("enabled,rights_status,health_status,access_mode,permitted_fields,terms_url")
      .eq("organization_id", ORG_ID)
      .eq("source_name", SOURCE)
      .eq("source_url", SOURCE_URL)
      .maybeSingle();
    if (permissionError) {
      return Response.json({ ok: false, error: "Grants.gov source permission preflight failed; no publisher request made." }, { status: 503 });
    }
    const requiredFields = ["id", "number", "title", "oppStatus", "openDate", "closeDate"];
    const permittedFields = Array.isArray(permission?.permitted_fields)
      ? permission.permitted_fields.filter((field: unknown): field is string => typeof field === "string")
      : [];
    if (permission?.enabled !== true ||
        permission?.rights_status !== "open_data" ||
        permission?.health_status !== "healthy" ||
        permission?.access_mode !== "public_no_key" ||
        permission?.terms_url !== "https://www.grants.gov/api/terms-conditions" ||
        requiredFields.some(field => !permittedFields.includes(field))) {
      return Response.json({
        ok: true,
        skipped: true,
        reason: "Grants.gov source is not enabled with healthy, open-data, public-no-key permission for every required field; no publisher request made.",
        safety: { publisherRequests: 0, databaseWrites: false },
      }, { status: 409 });
    }

    let parsed: unknown = {};
    try { parsed = await req.json(); } catch { /* empty body uses bounded default */ }
    const body = parsed && typeof parsed === "object" && !Array.isArray(parsed)
      ? parsed as { limit?: unknown; ids?: unknown }
      : {};
    const limitValue = Number(body.limit);
    const limit = Math.max(1, Math.min(MAX_RECORDS, Number.isFinite(limitValue) ? Math.floor(limitValue) : MAX_RECORDS));
    if (body.ids !== undefined && (
      !Array.isArray(body.ids) || body.ids.length < 1 || body.ids.length > MAX_RECORDS ||
      body.ids.some(id => typeof id !== "string" || !id.trim() || id.trim().length > 64) ||
      new Set(body.ids.map(id => typeof id === "string" ? id.trim() : "")).size !== body.ids.length
    )) {
      return Response.json({ error: "ids must contain 1–3 unique non-blank record IDs." }, { status: 400 });
    }
    const ids = Array.isArray(body.ids) ? body.ids.map(id => (id as string).trim()) : undefined;

    let query = db.from("sector_opportunities")
      .select("id,source_record_id,title")
      .eq("organization_id", ORG_ID)
      .eq("source_name", SOURCE)
      .not("source_record_id", "is", null)
      .order("created_at", { ascending: true })
      .limit(ids?.length ?? limit);
    if (ids) query = query.in("id", ids);
    const { data, error } = await query;
    if (error) return Response.json({ error: "Opportunity read failed." }, { status: 500 });
    const rows = data ?? [];
    if (ids && rows.length !== ids.length) {
      return Response.json({ error: "One or more requested Grants.gov records were not found in this workspace." }, { status: 404 });
    }

    const results = [];
    for (const row of rows) {
      const verification = await verifyOneGrantsGovSourceRecord({
        id: String(row.source_record_id ?? ""),
        title: String(row.title ?? ""),
      });
      results.push({ id: row.id, title: row.title, ...verification });
    }

    return Response.json({
      ok: results.length > 0 && results.every(item => item.ok && item.result?.verification !== "unverified"),
      verifier: "Grants.gov read-only current-status verifier",
      mode: "read_only_no_persistence",
      checked: results.length,
      results,
      safety: {
        publisherRequests: results.length * 2,
        databaseWrites: false,
        registryChanges: false,
        deadlineChanges: false,
        eligibilityChanges: false,
        queueChanges: false,
        submissionActions: false,
      },
      note: "Results are transient evidence only. No opportunity status, deadline, eligibility, queue or submission record is changed.",
    });
  }),
};
