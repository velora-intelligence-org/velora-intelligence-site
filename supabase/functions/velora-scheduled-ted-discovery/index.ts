import { withSupabase } from "npm:@supabase/server@1";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const API = "https://api.ted.europa.eu/v3/notices/search";
const SOURCE = "TED Europe public procurement Search API";
const SOURCE_URL = API;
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
    const body = await req.json().catch(() => ({}));
    const days = Math.max(1, Math.min(90, Number(body.days) || 30));
    const limit = Math.max(1, Math.min(100, Number(body.limit) || 100));
    const since = new Date(Date.now() - days * 86400000).toISOString().slice(0, 10).replace(/-/g, "");
    const query = "publication-date>=" + since + " AND notice-type=cn-standard SORT BY publication-date DESC";
    const now = new Date().toISOString();
    const runKey = crypto.randomUUID();
    let runId: string | null = null;
    let notices: Record<string, unknown>[] = [];
    const rows: Record<string, unknown>[] = [];
    let fetchedCount = 0;
    let candidateCount = 0;
    let insertedCount = 0;
    let rejectedCount = 0;

    try {
      const registryId = await assertScheduledSourceAllowed(db, ORG_ID, SOURCE, SOURCE_URL, ["title", "description", "source_url", "deadline", "buyer", "estimated_value", "classification"]);
      const { data: run, error: runError } = await db.from("sector_source_runs").insert({
        organization_id: ORG_ID, source_registry_id: registryId, source_name: SOURCE, importer_key: "ted",
        trigger_type: "scheduled", status: "running", idempotency_key: runKey,
        lease_token: runKey, heartbeat_at: now,
        attempt_number: 1, started_at: now, created_by: null
      }).select("id").single();
      if (runError) throw runError;
      runId = run.id;
      const response = await fetch(API, {
        method: "POST",
        headers: { "Content-Type": "application/json", "Accept": "application/json", "User-Agent": "VeloraScheduledDiscovery/1.0" },
        body: JSON.stringify({ query, fields: FIELDS, limit, page: 1, scope: "ALL", checkQuerySyntax: false, paginationMode: "PAGE_NUMBER" }),
        signal: AbortSignal.timeout(45000)
      });
      const raw = await response.text();
      if (!response.ok) throw new Error("TED API HTTP " + response.status + ": " + raw.slice(0, 500));
      const payload = JSON.parse(raw);
      if (payload.timedOut) throw new Error("TED query timed out.");
      const { data: fetchHeartbeatOk, error: fetchHeartbeatError } = await db.rpc("velora_heartbeat_source_run", {
        p_run_id: runId,
        p_lease_token: runKey
      });
      if (fetchHeartbeatError) throw fetchHeartbeatError;
      if (fetchHeartbeatOk !== true) throw new Error("TED importer lost ownership after fetching notices.");

      notices = Array.isArray(payload.notices) ? payload.notices : [];
      fetchedCount = notices.length;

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
      candidateCount = rows.length;
      rejectedCount = Math.max(0, fetchedCount - candidateCount);

      let inserted = 0;
      for (let offset = 0; offset < rows.length; offset += 50) {
        const { data: heartbeatOk, error: heartbeatError } = await db.rpc("velora_heartbeat_source_run", {
          p_run_id: runId,
          p_lease_token: runKey
        });
        if (heartbeatError) throw heartbeatError;
        if (heartbeatOk !== true) throw new Error("TED importer lost ownership before writing an opportunity batch.");
        const { data, error } = await db.from("sector_opportunities")
          .upsert(rows.slice(offset, offset + 50), { onConflict: "organization_id,duplicate_key", ignoreDuplicates: true })
          .select("id");
        if (error) throw error;
        inserted += data?.length ?? 0;
        insertedCount = inserted;
      }
      const { data: finalized, error: ledgerError } = await db.rpc("velora_finalize_source_run", {
        p_run_id: runId,
        p_lease_token: runKey,
        p_status: "succeeded",
        p_fetched_count: notices.length,
        p_candidate_count: rows.length,
        p_inserted_count: inserted,
        p_duplicate_count: Math.max(0, rows.length - inserted),
        p_rejected_count: Math.max(0, notices.length - rows.length),
        p_error_count: 0,
        p_error_summary: null,
        p_next_retry_at: null,
        p_result_summary: { query, days, limit, total_matching_notices: payload.totalNoticeCount ?? null }
      });
      if (ledgerError) throw ledgerError;
      if (finalized !== true) throw new Error("TED importer lost ownership before finalization.");
      return Response.json({
        ok: true, importer: "TED", organization_id: ORG_ID, run_id: runId,
        notices_returned: notices.length, valid_records: rows.length,
        inserted, duplicates_or_existing: Math.max(0, rows.length - inserted),
        total_matching_notices: payload.totalNoticeCount ?? null,
        checked_at: now, note: "Imported records remain unverified; eligibility is unknown. Review each notice before pursuing it."
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "Scheduled TED import failed.";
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
        if (finalizationError) console.error("TED source-run failure finalization failed:", finalizationError);
      }

      return Response.json({ ok: false, importer: "TED", error: message, finalization_error: finalizationError, checked_at: now }, { status: 502 });
    }
  })
};