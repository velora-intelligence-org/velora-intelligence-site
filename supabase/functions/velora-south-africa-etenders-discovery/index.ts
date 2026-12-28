import { fetchOcdsJson } from "../_shared/ocds-fetch.ts";
import { withSupabase } from "npm:@supabase/server@1";

const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const API = "https://ocds-api.etenders.gov.za/api/OCDSReleases";
const SOURCE = "South Africa National Treasury eTenders OCDS API";
const TERMS_URL = "https://data.etenders.gov.za/Home/LearnMore";
const SOURCE_URL = API;

function textValue(v: unknown): string {
  if (v == null) return "";
  if (typeof v === "string" || typeof v === "number") return String(v);
  if (Array.isArray(v)) return v.map(textValue).filter(Boolean).join("; ");
  return "";
}
function iso(v: unknown): string | null {
  if (!v) return null;
  const d = new Date(String(v));
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}
function classify(v: string): { sector: string; hits: string[] } {
  const rules: [string, string[]][] = [
    ["energy", ["energy","electricity","solar","power","fuel","gas","petroleum","renewable","grid"]],
    ["construction", ["construction","building","road","bridge","civil works","infrastructure"]],
    ["technology", ["software","information technology","computer","cyber","digital","network","data"]],
    ["healthcare", ["health","medical","hospital","clinic","pharmaceutical","medicine"]],
    ["education", ["education","school","college","university","training","learning","teaching"]],
    ["transport", ["transport","vehicle","fleet","logistics","road","rail","bus","truck"]],
    ["agriculture", ["agriculture","farm","livestock","food","irrigation","seed"]],
    ["aviation", ["aviation","airport","aircraft","aerospace"]],
    ["maritime", ["maritime","port","shipping","vessel","harbour","harbor"]],
    ["manufacturing", ["manufacturing","factory","industrial","production"]],
    ["finance", ["finance","banking","insurance","payment","accounting"]],
    ["professional_services", ["consulting","professional services","audit","legal","advisory"]],
  ];
  const source = v.toLowerCase();
  let best = { sector: "public_sector", hits: [] as string[] };
  for (const [sector, words] of rules) {
    const hits = words.filter(w => source.includes(w));
    if (hits.length > best.hits.length) best = { sector, hits };
  }
  return best;
}

export default {
  fetch: withSupabase({ auth: "secret:velora_scheduler" }, async (req, ctx) => {
    if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405 });
    const db = ctx.supabaseAdmin;
    const now = new Date().toISOString();
    const date = now.slice(0, 10);
    const runKey = crypto.randomUUID();
    let runId: string | null = null;
    try {
      const { data: run, error: runError } = await db.from("sector_source_runs").insert({
        organization_id: ORG_ID, source_name: SOURCE, importer_key: "south_africa_etenders",
        trigger_type: "scheduled", status: "running", idempotency_key: runKey,
        attempt_number: 1, started_at: now, created_by: null
      }).select("id").single();
      if (runError) throw runError;
      runId = run.id;

      const pageSize = 100;
      const maxPages = 20;
      const releases: Record<string, unknown>[] = [];
      let pagesFetched = 0;
      for (let page = 1; page <= maxPages; page++) {
        const url = API + "?PageNumber=" + page + "&PageSize=" + pageSize + "&dateFrom=" + date + "&dateTo=" + date;
        const payload = await fetchOcdsJson(url);
        const pageReleases = Array.isArray(payload.releases) ? payload.releases as Record<string, unknown>[] : [];
        pagesFetched++;
        releases.push(...pageReleases);
        const links = (payload.links ?? {}) as Record<string, unknown>;
        if (!links.next || pageReleases.length === 0) break;
      }

      const rows: Record<string, unknown>[] = [];
      let rejected = 0;
      for (const release of releases) {
        const tender = (release.tender ?? {}) as Record<string, unknown>;
        const initiation = textValue(release.initiationType).toLowerCase();
        const ocid = textValue(release.ocid).trim();
        const releaseId = textValue(release.id).trim();
        const deadline = iso((tender.tenderPeriod as Record<string, unknown> | undefined)?.endDate);
        if (!ocid || !releaseId || initiation !== "tender" || !deadline || new Date(deadline).getTime() <= Date.now()) {
          rejected++;
          continue;
        }
        const title = textValue(tender.title) || textValue(tender.description) || ocid;
        const buyerObj = (release.buyer ?? {}) as Record<string, unknown>;
        const entityObj = (tender.procuringEntity ?? {}) as Record<string, unknown>;
        const buyer = textValue(entityObj.name) || textValue(buyerObj.name) || null;
        const description = textValue(tender.description);
        const method = textValue(tender.procurementMethod);
        const methodDetails = textValue(tender.procurementMethodDetails);
        const category = textValue(tender.mainProcurementCategory);
        const documents = Array.isArray(tender.documents) ? tender.documents as Record<string, unknown>[] : [];
        const documentUrls = documents.map(d => textValue(d.url)).filter(u => /^https:\/\//i.test(u));
        const documentTitles = documents.map(d => textValue(d.title)).filter(Boolean);
        const awardNoticeDocument = documents.some(d => /notification\s+of\s+award|award\s+to\s+successful|regret\s+letter/i.test(textValue(d.title) + " " + textValue(d.description)));
        if (awardNoticeDocument) { rejected++; continue; }
        const valueObj = (tender.value ?? {}) as Record<string, unknown>;
        const amountRaw = valueObj.amount;
        const amount = amountRaw != null && Number.isFinite(Number(amountRaw)) && Number(amountRaw) > 0 ? Number(amountRaw) : null;
        const currency = textValue(valueObj.currency).toUpperCase();
        const published = iso(release.date);
        const sectorMatch = classify(title + " " + description + " " + category + " " + methodDetails);
        const evidence = [
          "OCID: " + ocid,
          "Release ID: " + releaseId,
          buyer ? "Buyer: " + buyer : null,
          "Country: South Africa",
          published ? "Release date: " + published : null,
          "Tender deadline: " + deadline,
          method ? "Procurement method: " + method : null,
          category ? "Procurement category: " + category : null,
          documentTitles.length ? "Documents: " + documentTitles.join("; ") : null,
          documentUrls.length ? "Official document URLs: " + documentUrls.join("; ") : null
        ].filter(Boolean).join(" | ").slice(0, 5000);
        rows.push({
          organization_id: ORG_ID, created_by: null, sector: sectorMatch.sector,
          opportunity_type: "South Africa public procurement tender",
          opportunity_category: "public_procurement",
          title: title.slice(0, 240), buyer_or_counterparty: buyer, country: "South Africa",
          country_code: "ZA", description: (description || evidence).slice(0, 8000),
          deadline_at: deadline, published_at: published,
          source_name: SOURCE, original_source_name: SOURCE,
          source_url: documentUrls[0] || "https://www.etenders.gov.za/",
          submission_route: "official_portal",
          submission_url: "https://www.etenders.gov.za/",
          evidence_excerpt: evidence, evidence_captured_at: now,
          source_record_id: releaseId, source_reference_id: ocid,
          source_provider_key: "south_africa_etenders",
          estimated_value: amount, currency: /^[A-Z]{3}$/.test(currency) ? currency : null,
          status: "new", eligibility_status: "unknown", match_score: 0,
          match_explanation: {
            method: "Official South Africa National Treasury OCDS release import",
            ocid, release_id: releaseId, procurement_method: method || null,
            procurement_category: category || null, sector_keyword_hits: sectorMatch.hits,
            eligibility_verified: false, current_open_status_verified: false,
            review_required: true
          },
          duplicate_key: "ZA:ETENDERS:" + releaseId,
          source_verified: false,
          next_action: "Open the official eTender portal, verify current status and complete tender documents, confirm supplier registration and bidder eligibility, and check the exact submission instructions and deadline."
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

      const { error: registryError } = await db.from("sector_source_registry").upsert({
        organization_id: ORG_ID, created_by: null, sector: "public_sector",
        source_name: SOURCE, source_type: "official_api", source_url: SOURCE_URL,
        access_mode: "public_no_key", terms_url: TERMS_URL, enabled: true,
        health_status: "healthy", rights_status: "open_data", coverage_scope: "single_country",
        country_codes: ["ZA"], refresh_interval_minutes: 1440,
        last_checked_at: now, last_success_at: now, last_error: null,
        rate_limit_policy: "Daily sequential GET polling, PageSize=100, max 20 pages. Only current UTC publication date is queried. Honor 429/5xx with backoff and stop on 401/403. No bulk document downloads.",
        notes: "Official South Africa National Treasury OCDS API. Daily current-date poll. Last verified run records page count, fetched releases, future-deadline tender candidates, inserts, and duplicates. Source records remain source_verified=false and eligibility_status=unknown; data represents only procurement shared with National Treasury and is not complete national coverage."
      }, { onConflict: "organization_id,source_name,source_url" });
      if (registryError) throw registryError;

      const { error: completionError } = await db.from("sector_source_runs").update({
        status: "succeeded", fetched_count: releases.length, candidate_count: rows.length,
        inserted_count: inserted, duplicate_count: Math.max(0, rows.length - inserted),
        rejected_count: rejected, completed_at: new Date().toISOString(),
        result_summary: { date, page_size: pageSize, pages_fetched: pagesFetched, releases_fetched: releases.length, future_tender_candidates: rows.length, rejected_non_tender_or_expired: rejected }
      }).eq("id", runId);
      if (completionError) throw new Error("Source run completion could not be recorded: " + completionError.message);

      return Response.json({
        ok: true, importer: "south_africa_etenders", run_id: runId,
        date, pages_fetched: pagesFetched, releases_fetched: releases.length,
        future_tender_candidates: rows.length, inserted,
        duplicates_or_existing: Math.max(0, rows.length - inserted), rejected,
        note: "Source records are not independently verified; eligibility remains unknown."
      });
    } catch (error) {
      const message = error instanceof Error ? error.message : "South Africa eTenders import failed.";
      if (runId) {
        const { error: failureRecordError } = await db.from("sector_source_runs").update({
          status: "failed", error_count: 1, error_summary: message.slice(0, 1000),
          completed_at: new Date().toISOString(),
          next_retry_at: new Date(Date.now() + 6 * 60 * 60 * 1000).toISOString()
        }).eq("id", runId);
        if (failureRecordError) console.error("Could not persist failed source-run status:", failureRecordError.message);
      }
      const { error: registryError } = await db.from("sector_source_registry").update({
        enabled: false, health_status: "degraded", last_checked_at: now,
        last_error: message.slice(0, 1000)
      }).eq("organization_id", ORG_ID).eq("source_name", SOURCE).eq("source_url", SOURCE_URL);
      if (registryError) console.error("Could not persist degraded source-registry status:", registryError.message);
      return Response.json({ ok: false, importer: "south_africa_etenders", error: message }, { status: 502 });
    }
  })
};