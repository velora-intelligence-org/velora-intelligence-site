import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const ORG_NAME = "VELORA INTELLIGENCE";
const SOURCE_NAME = "Nigeria BPP NOCOPO OCDS 2026 dataset";
const DATASET_URL = "https://data.open-contracting.org/en/publication/64/download?name=2026.jsonl.gz";
const DATASET_PAGE = "https://data.open-contracting.org/en/publication/64";
const PORTAL_URL = "https://nocopo.bpp.gov.ng/";
const LICENSE_URL = "https://nocopo.bpp.gov.ng/license";
const ALLOWED_ORIGINS = new Set([
  "https://odorhenry002.github.io",
  "http://localhost:3000",
  "http://127.0.0.1:3000"
]);

const SECTORS: [string, string[]][] = [
  ["real_estate", ["real estate","property","housing","building","land development"]],
  ["aviation", ["aviation","airport","aircraft","airline","aerospace"]],
  ["energy", ["energy","oil","gas","power","electricity","solar","renewable","grid","pipeline","refinery"]],
  ["construction", ["construction","infrastructure","road","bridge","civil works","engineering"]],
  ["technology", ["software","artificial intelligence","cybersecurity","data center","digital","information technology","cloud"]],
  ["finance", ["banking","finance","insurance","fintech","financial services","payment"]],
  ["agriculture", ["agriculture","agricultural","farm","farming","food processing","irrigation","livestock"]],
  ["healthcare", ["healthcare","hospital","medical","pharmaceutical","clinic","public health","diagnostic"]],
  ["transport", ["transport","logistics","fleet","railway","rail","truck","bus","freight"]],
  ["maritime", ["maritime","port","shipping","vessel","shipyard","harbor","harbour"]],
  ["manufacturing", ["manufacturing","factory","industrial plant","production line","industrial equipment"]],
  ["mining", ["mining","minerals","mineral","quarry","geological","ore"]],
  ["telecoms", ["telecommunications","telecom","broadband","fiber optic","fibre optic","mobile network","5g"]],
  ["education", ["education","school","university","training","vocational","research institute"]],
  ["professional_services", ["consulting","feasibility study","technical assistance","advisory","professional services","capacity building"]],
  ["hospitality", ["hotel","hospitality","tourism","resort","travel","visitor"]],
  ["public_sector", ["government","municipal","public sector","public procurement","ministry","public works"]]
];

function responseHeaders(origin: string | null) {
  const allowed = origin && ALLOWED_ORIGINS.has(origin) ? origin : "https://odorhenry002.github.io";
  return {
    "Access-Control-Allow-Origin": allowed,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin"
  };
}
function textValue(value: unknown): string {
  if (value == null) return "";
  if (typeof value === "string" || typeof value === "number") return String(value).trim();
  if (Array.isArray(value)) return value.map(textValue).filter(Boolean).join("; ");
  if (typeof value === "object") {
    const obj = value as Record<string, unknown>;
    for (const key of ["en","eng","und"]) if (obj[key]) return textValue(obj[key]);
    return Object.values(obj).map(textValue).filter(Boolean).join("; ");
  }
  return "";
}
function validHttps(value: unknown): string | null {
  try {
    const url = new URL(textValue(value));
    return url.protocol === "https:" ? url.toString() : null;
  } catch { return null; }
}
function isoDate(value: unknown): string | null {
  const raw = textValue(value);
  if (!raw) return null;
  const date = new Date(raw);
  if (Number.isNaN(date.getTime())) return null;
  const year = date.getUTCFullYear();
  if (year < 2020 || year > 2100) return null;
  return date.toISOString();
}
function classify(value: string) {
  const lower = value.toLowerCase();
  let best = { sector: "public_sector", hits: [] as string[] };
  for (const [sector, words] of SECTORS) {
    const hits = words.filter((word) => lower.includes(word));
    if (hits.length > best.hits.length) best = { sector, hits };
  }
  return best;
}
function releaseList(record: Record<string, unknown>): Record<string, unknown>[] {
  const releases = Array.isArray(record.releases) ? record.releases : [];
  return releases.filter((r): r is Record<string, unknown> => !!r && typeof r === "object");
}
function latestRelease(record: Record<string, unknown>): Record<string, unknown> {
  const releases = releaseList(record);
  return releases.length ? releases[releases.length - 1] : record;
}
function firstDocumentUrl(release: Record<string, unknown>, tender: Record<string, unknown>): string {
  const docs = [
    ...(Array.isArray(tender.documents) ? tender.documents : []),
    ...(Array.isArray(release.documents) ? release.documents : [])
  ];
  for (const doc of docs) {
    if (doc && typeof doc === "object") {
      const url = validHttps((doc as Record<string, unknown>).url);
      if (url) return url;
    }
  }
  return PORTAL_URL;
}
function parseRecord(line: string): Record<string, unknown> | null {
  try {
    const value = JSON.parse(line);
    return value && typeof value === "object" ? value as Record<string, unknown> : null;
  } catch { return null; }
}

Deno.serve(async (req) => {
  const headers = responseHeaders(req.headers.get("Origin"));
  if (req.method === "OPTIONS") return new Response("ok", { headers });
  if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405, headers });
  const authorization = req.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return Response.json({ error: "A signed-in Velora session is required." }, { status: 401, headers });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const publicKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  if (!supabaseUrl || !publicKey) {
    return Response.json({ error: "Supabase public environment configuration is missing." }, { status: 500, headers });
  }
  const db = createClient(supabaseUrl, publicKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authorization } }
  });

  let runId: string | null = null;
  let organizationId: string | null = null;
  let registryId: string | null = null;
  const checkedAt = new Date().toISOString();

  try {
    const { data: userData, error: userError } = await db.auth.getUser(authorization.slice(7));
    if (userError || !userData.user) {
      return Response.json({ error: "Session could not be authenticated." }, { status: 401, headers });
    }
    const { data: memberships, error: membershipError } = await db.from("organization_members")
      .select("organization_id,organizations(name)")
      .eq("user_id", userData.user.id);
    if (membershipError) throw membershipError;
    const membership = (memberships ?? []).find((m: any) =>
      String(m.organizations?.name ?? "").trim().toUpperCase() === ORG_NAME
    );
    if (!membership) return Response.json({ error: "Velora Intelligence organisation membership is required." }, { status: 403, headers });
    organizationId = membership.organization_id;

    const { data: registry, error: registryLookupError } = await db.from("sector_source_registry")
      .select("id, enabled, rights_status")
      .eq("organization_id", organizationId)
      .eq("source_name", SOURCE_NAME)
      .eq("source_url", DATASET_PAGE)
      .maybeSingle();
    if (registryLookupError) throw registryLookupError;
    registryId = registry?.id ?? null;
    if (!registry || registry.enabled !== true || registry.rights_status !== "open_data") {
      return Response.json({
        error: "NOCOPO importer paused: the source must be explicitly enabled and its reuse rights must be reviewed as open_data before importing.",
        source_enabled: registry?.enabled ?? false,
        rights_status: registry?.rights_status ?? "missing_registry_record"
      }, { status: 409, headers });
    }

    const { data: run, error: runError } = await db.from("sector_source_runs").insert({
      organization_id: organizationId,
      source_registry_id: registryId,
      source_name: SOURCE_NAME,
      importer_key: "nocopo_ocds_2026",
      trigger_type: "manual",
      status: "running",
      idempotency_key: crypto.randomUUID(),
      attempt_number: 1,
      started_at: checkedAt,
      created_by: userData.user.id,
      result_summary: { dataset: DATASET_URL, license: "ODC Public Domain Dedication and Licence", scope: "2026 annual release only" }
    }).select("id").single();
    if (runError) throw runError;
    runId = run.id;

    const download = await fetch(DATASET_URL, {
      headers: { "Accept": "application/gzip, application/octet-stream", "User-Agent": "Velora-NOCOPO-OCDS-Importer/1.0" },
      signal: AbortSignal.timeout(45000)
    });
    if (!download.ok) throw new Error("NOCOPO OCDS download returned HTTP " + download.status);
    const compressed = await download.arrayBuffer();
    if (compressed.byteLength > 5 * 1024 * 1024) throw new Error("Annual OCDS download exceeded the 5 MB compressed safety limit.");
    const compressedStream = new Response(compressed).body;
    if (!compressedStream) throw new Error("OCDS download body was empty.");
    const decompressed = await new Response(compressedStream.pipeThrough(new DecompressionStream("gzip"))).text();
    if (decompressed.length > 30 * 1024 * 1024) throw new Error("Decompressed OCDS data exceeded the 30 MB processing limit.");

    const lines = decompressed.split(/\r?\n/).filter((line) => line.trim().length > 0);
    if (!lines.length) throw new Error("NOCOPO OCDS file contained no JSONL records.");

    const rows: Record<string, unknown>[] = [];
    let malformed = 0;
    let notOpen = 0;
    let noTender = 0;
    const now = new Date();
    for (const line of lines.slice(0, 5000)) {
      const record = parseRecord(line);
      if (!record) { malformed++; continue; }
      const release = latestRelease(record);
      const tender = (release.tender && typeof release.tender === "object")
        ? release.tender as Record<string, unknown>
        : (record.tender && typeof record.tender === "object" ? record.tender as Record<string, unknown> : null);
      if (!tender) { noTender++; continue; }

      const status = textValue(tender.status).toLowerCase();
      const deadline = isoDate((tender.tenderPeriod as Record<string, unknown> | undefined)?.endDate);
      if (status !== "active" || !deadline || new Date(deadline) <= now) { notOpen++; continue; }

      const buyer = (release.buyer && typeof release.buyer === "object")
        ? release.buyer as Record<string, unknown>
        : (record.buyer && typeof record.buyer === "object" ? record.buyer as Record<string, unknown> : {});
      const buyerAddress = (buyer.address && typeof buyer.address === "object")
        ? buyer.address as Record<string, unknown> : {};
      const title = textValue(tender.title) || textValue(tender.description);
      const ocid = textValue(record.ocid) || textValue(release.ocid);
      if (!title || !ocid) { malformed++; continue; }

      const description = textValue(tender.description) || title;
      const buyerName = textValue(buyer.name) || null;
      const country = textValue(buyerAddress.countryName) || textValue(buyerAddress.country) || null;
      const region = textValue(buyerAddress.region) || null;
      const city = textValue(buyerAddress.locality) || null;
      const value = (tender.value && typeof tender.value === "object")
        ? tender.value as Record<string, unknown> : {};
      const amountRaw = value.amount;
      const amount = amountRaw != null && Number.isFinite(Number(amountRaw)) && Number(amountRaw) >= 0 ? Number(amountRaw) : null;
      const currencyRaw = textValue(value.currency).toUpperCase();
      const classification = classify(title + " " + description + " " + buyerName);
      const sourceUrl = firstDocumentUrl(release, tender);
      const excerpt = [
        "OCID: " + ocid,
        "Tender status: " + status,
        "Buyer: " + (buyerName ?? "Not stated"),
        "Country: " + (country ?? "Not stated"),
        "Tender deadline: " + deadline,
        "Dataset: NOCOPO 2026 OCDS release"
      ].join(" | ").slice(0, 2800);

      rows.push({
        organization_id: organizationId,
        created_by: userData.user.id,
        sector: classification.sector,
        opportunity_type: "NOCOPO public procurement tender (OCDS active status; review required)",
        title: title.slice(0, 240),
        buyer_or_counterparty: buyerName,
        country,
        region,
        city,
        description: description.slice(0, 5000),
        deadline_at: deadline,
        published_at: isoDate(release.date),
        source_name: SOURCE_NAME,
        source_url: sourceUrl,
        evidence_excerpt: excerpt,
        evidence_captured_at: new Date().toISOString(),
        source_record_id: ocid.slice(0, 500),
        estimated_value: amount,
        currency: /^[A-Z]{3}$/.test(currencyRaw) ? currencyRaw : null,
        status: "new",
        eligibility_status: "unknown",
        match_score: 0,
        match_explanation: {
          method: "NOCOPO OCDS annual 2026 dataset; deterministic sector classification",
          sector_keyword_hits: classification.hits,
          ocds_tender_status: status,
          source_license: "ODC Public Domain Dedication and Licence",
          source_verified: false,
          eligibility_verified: false,
          review_required: true,
          caution: "OCDS publisher documents date inconsistencies. Confirm the live notice and deadline on the original NOCOPO record before pursuing."
        },
        duplicate_key: "NOCOPO:" + ocid,
        source_verified: false,
        next_action: "Open the original NOCOPO tender, verify current status and deadline, bidder eligibility, registrations and required documents."
      });
    }

    let inserted = 0;
    for (let offset = 0; offset < rows.length; offset += 50) {
      const { data, error } = await db.from("sector_opportunities")
        .upsert(rows.slice(offset, offset + 50), {
          onConflict: "organization_id,duplicate_key",
          ignoreDuplicates: true
        }).select("id");
      if (error) throw error;
      inserted += data?.length ?? 0;
    }

    const summary = {
      dataset: DATASET_URL,
      scope: "2026 annual OCDS release",
      total_jsonl_lines: lines.length,
      lines_processed: Math.min(lines.length, 5000),
      active_future_tender_candidates: rows.length,
      inserted,
      duplicates_or_existing: Math.max(0, rows.length - inserted),
      malformed,
      no_tender_stage: noTender,
      excluded_not_active_or_no_valid_future_deadline: notOpen,
      source_license: "ODC Public Domain Dedication and Licence"
    };
    const { error: registryError } = await db.from("sector_source_registry").upsert({
      organization_id: organizationId,
      created_by: userData.user.id,
      sector: "public_sector",
      source_name: SOURCE_NAME,
      source_type: "public_portal",
      source_url: DATASET_PAGE,
      access_mode: "public_no_key",
      terms_url: LICENSE_URL,
      enabled: true,
      rights_status: "open_data",
      health_status: "healthy",
      last_checked_at: new Date().toISOString(),
      last_success_at: new Date().toISOString(),
      last_error: null,
      notes: "Manual on-demand importer for the 2026 NOCOPO OCDS JSONL.GZ annual release. Imports only OCDS tender.status=active records with a valid future tenderPeriod.endDate (2020–2100 guard). Does not import historical awards/contracts as open tenders. All inserted rows remain source_verified=false and eligibility_status=unknown; original notice review is mandatory. Publisher documents date-quality issues."
    }, { onConflict: "organization_id,source_name,source_url" });
    if (registryError) throw registryError;

    if (runId) {
      const { error: ledgerError } = await db.from("sector_source_runs").update({
        status: "succeeded",
        fetched_count: lines.length,
        candidate_count: rows.length,
        inserted_count: inserted,
        duplicate_count: Math.max(0, rows.length - inserted),
        rejected_count: malformed + noTender + notOpen,
        completed_at: new Date().toISOString(),
        result_summary: summary
      }).eq("id", runId);
      if (ledgerError) throw ledgerError;
    }
    return Response.json({ ok: true, importer: "NOCOPO OCDS 2026", run_id: runId, ...summary,
      note: "A successful import does not verify a tender or the user's eligibility. Every candidate requires review against the original NOCOPO notice." }, { headers });
  } catch (error) {
    const message = error instanceof Error ? error.message : "NOCOPO import failed.";
    if (runId) {
      await db.from("sector_source_runs").update({
        status: "failed",
        error_count: 1,
        error_summary: message.slice(0, 1000),
        completed_at: new Date().toISOString(),
        next_retry_at: new Date(Date.now() + 60 * 60 * 1000).toISOString()
      }).eq("id", runId);
    }
    return Response.json({ ok: false, importer: "NOCOPO OCDS 2026", error: message }, { status: 502, headers });
  }
});
