import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { assertScheduledSourceAllowed } from "../_shared/source-rights-preflight.ts";

const cors = {
  "Access-Control-Allow-Origin": "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin"
};
const FEED_URL = "https://ustda.gov/feed/?post_type=trade_lead";
const TERMS_URL = "https://ustda.gov/ustda-developer-application-programming-interfaces-apis/";
const SOURCE_NAME = "USTDA Trade Leads public XML feed";
const sectors: [string, string[]][] = [
  ["real_estate", ["real estate","property","housing","building","commercial space","land development"]],
  ["aviation", ["aviation","airport","aircraft","airline","aerospace","hangar","air navigation"]],
  ["energy", ["energy","oil","gas","power","electricity","solar","renewable","grid","pipeline","refinery"]],
  ["construction", ["construction","infrastructure","road","bridge","civil works","engineering works"]],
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

function xmlValue(block: string, tag: string) {
  const escaped = tag.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const match = block.match(new RegExp("<" + escaped + "(?:\\s[^>]*)?>([\\s\\S]*?)<\\/" + escaped + ">", "i"));
  return match?.[1] ?? "";
}
function decodeXml(value: string) {
  return value.replace(/<!\[CDATA\[([\s\S]*?)\]\]>/g, "$1")
    .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
    .replace(/&#x([0-9a-f]+);/gi, (_, n) => String.fromCodePoint(parseInt(n, 16)))
    .replace(/&amp;/g, "&").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
    .replace(/&quot;/g, '"').replace(/&#39;|&apos;/g, "'");
}
function plainText(value: string) {
  return decodeXml(value).replace(/<script[\s\S]*?<\/script>/gi, " ")
    .replace(/<style[\s\S]*?<\/style>/gi, " ").replace(/<[^>]+>/g, " ")
    .replace(/\s+/g, " ").trim();
}
function classify(text: string) {
  const lower = text.toLowerCase();
  let best = { sector: "public_sector", hits: [] as string[] };
  for (const [sector, words] of sectors) {
    const hits = words.filter((word) => lower.includes(word));
    if (hits.length > best.hits.length) best = { sector, hits };
  }
  return best;
}
function canonicalUrl(value: string) {
  try {
    const url = new URL(value.trim());
    if (url.protocol !== "https:") return null;
    url.hash = "";
    for (const key of [...url.searchParams.keys()]) {
      if (/^(utm_|fbclid$|gclid$)/i.test(key)) url.searchParams.delete(key);
    }
    return url.toString();
  } catch { return null; }
}
function dateOrNull(value: string) {
  const d = new Date(value);
  return Number.isNaN(d.getTime()) ? null : d.toISOString();
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return Response.json({ error: "POST required." }, { status: 405, headers: cors });
  const auth = req.headers.get("Authorization");
  if (!auth?.startsWith("Bearer ")) return Response.json({ error: "A signed-in Velora session is required." }, { status: 401, headers: cors });

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const publicKey = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  if (!supabaseUrl || !publicKey) return Response.json({ error: "Supabase public environment configuration is missing." }, { status: 500, headers: cors });

  const db = createClient(supabaseUrl, publicKey, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: auth } }
  });
  let registryDb: any = null;
  let sourceRunId: string | null = null;
  let runKey: string | null = null;
  let fetchedCount = 0, candidateCount = 0, insertedCount = 0, rejectedCount = 0;

  try {
    const { data: userData, error: userError } = await db.auth.getUser(auth.slice(7));
    if (userError || !userData.user) return Response.json({ error: "Session could not be authenticated." }, { status: 401, headers: cors });
    const { data: memberships, error: membershipError } = await db.from("organization_members")
      .select("organization_id,organizations(name)")
      .eq("user_id", userData.user.id)
      .order("created_at", { ascending: true });
    if (membershipError) throw membershipError;
    if (!memberships?.length) return Response.json({ error: "No organisation membership is available." }, { status: 403, headers: cors });
    const membership = memberships.find((m: any) => String(m.organizations?.name ?? "").trim() === "VELORA INTELLIGENCE") ?? memberships[0];
    const organizationId = membership.organization_id;
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!serviceRoleKey) return Response.json({ error: "Trusted source-registry writer is unavailable." }, { status: 503, headers: cors });
    registryDb = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
    const sourceRegistryId=await assertScheduledSourceAllowed(registryDb, organizationId, SOURCE_NAME, FEED_URL,
      ["title","description","link","pubDate"]);
    runKey = crypto.randomUUID();
    const {data:sourceRun,error:sourceRunError}=await registryDb.from("sector_source_runs").insert({
     organization_id:organizationId,source_registry_id:sourceRegistryId,source_name:SOURCE_NAME,
     importer_key:"ustda_manual_import",trigger_type:"manual",status:"running",
     idempotency_key:runKey,lease_token:runKey,heartbeat_at:new Date().toISOString(),
     attempt_number:1,started_at:new Date().toISOString(),created_by:userData.user.id
    }).select("id").single();
    if(sourceRunError)throw sourceRunError;sourceRunId=sourceRun.id;
    const assertLease = async () => {
      if (!sourceRunId || !runKey) throw new Error("USTDA importer has no source-run lease.");
      const { data, error } = await registryDb.rpc("velora_heartbeat_source_run", { p_run_id: sourceRunId, p_lease_token: runKey });
      if (error || data !== true) throw new Error("USTDA importer lost source-run lease ownership.");
    };
    const response = await fetch(FEED_URL, {
      headers: { "Accept": "application/rss+xml, application/xml, text/xml", "User-Agent": "VeloraOpportunityImporter/1.0 (+https://odorhenry002.github.io/veloria-intelligence-site/)" },
      signal: AbortSignal.timeout(20000)
    });
    if (!response.ok) throw new Error("USTDA feed returned HTTP " + response.status);
    const xml = await response.text();
    if (!/<rss|<feed/i.test(xml)) throw new Error("USTDA response was not recognisable XML feed data.");

    const now = new Date().toISOString();
    const itemBlocks = [...xml.matchAll(/<item\b[\s\S]*?<\/item>/gi)].map((m) => m[0]).slice(0, 60);
    fetchedCount = itemBlocks.length;
    await assertLease();
    const rows = [];
    for (const block of itemBlocks) {
      const title = plainText(xmlValue(block, "title"));
      const linkRaw = plainText(xmlValue(block, "link"));
      const sourceUrl = canonicalUrl(linkRaw);
      if (!title || !sourceUrl) { rejectedCount++; continue; }
      const descriptionRaw = xmlValue(block, "description") || xmlValue(block, "content:encoded");
      const excerpt = (plainText(descriptionRaw) || title).slice(0, 2800);
      const guid = plainText(xmlValue(block, "guid")) || sourceUrl;
      const published = dateOrNull(plainText(xmlValue(block, "pubDate")));
      const classification = classify(title + " " + excerpt);
      rows.push({
        organization_id: organizationId,
        created_by: userData.user.id,
        sector: classification.sector,
        opportunity_type: "Public trade lead / procurement notice",
        title: title.slice(0, 240),
        description: excerpt.slice(0, 5000),
        published_at: published,
        source_name: SOURCE_NAME,
        source_url: sourceUrl,
        evidence_excerpt: excerpt,
        evidence_captured_at: now,
        source_record_id: guid.slice(0, 500),
        status: "new",
        eligibility_status: "unknown",
        match_score: 0,
        match_explanation: {
          method: "USTDA public feed import; deterministic keyword sector classification",
          sector_keyword_hits: classification.hits,
          eligibility_verified: false,
          source_record_review_required: true
        },
        duplicate_key: sourceUrl,
        source_verified: false,
        next_action: "Review source notice, geography, eligibility, buyer/counterparty and deadline."
      });
    }

    candidateCount = rows.length;
    let saved = 0;
    if (rows.length) {
      await assertLease();
      const { data, error } = await db.from("sector_opportunities")
        .upsert(rows, { onConflict: "organization_id,duplicate_key", ignoreDuplicates: true })
        .select("id");
      if (error) throw error;
      saved = data?.length ?? 0;
      insertedCount = saved;
    }
    await assertLease();
    const { data: finalized, error: runUpdateError } = await registryDb.rpc("velora_finalize_source_run", {
      p_run_id: sourceRunId, p_lease_token: runKey, p_status: "succeeded",
      p_fetched_count: itemBlocks.length, p_candidate_count: rows.length, p_inserted_count: saved,
      p_duplicate_count: Math.max(0, rows.length - saved), p_rejected_count: rejectedCount,
      p_error_count: 0, p_error_summary: null, p_next_retry_at: null,
      p_result_summary: { feed_items_examined: itemBlocks.length }
    });
    if (runUpdateError) throw runUpdateError;
    if (finalized !== true) throw new Error("USTDA importer lost source-run lease before finalization.");
    return Response.json({
      ok: true,
      source: SOURCE_NAME,
      feed_items_examined: itemBlocks.length,
      valid_records_found: rows.length,
      new_records_saved: saved,
      duplicates_or_existing_records: Math.max(0, rows.length - saved),
      note: "Imported records are unverified leads. Confirm country, applicant eligibility, deadlines, counterparty and the full notice before pursuing. USTDA describes these trade leads as opportunities intended for U.S. companies."
    }, { headers: cors });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Import failed.";
    let finalizationError: string | null = null;
    if (sourceRunId && registryDb && runKey) {
      const { data: finalized, error: finalizeError } = await registryDb.rpc("velora_finalize_source_run", {
        p_run_id: sourceRunId, p_lease_token: runKey, p_status: "failed",
        p_fetched_count: fetchedCount, p_candidate_count: candidateCount, p_inserted_count: insertedCount,
        p_duplicate_count: Math.max(0, candidateCount - insertedCount), p_rejected_count: rejectedCount,
        p_error_count: 1, p_error_summary: message.slice(0, 1000), p_next_retry_at: null,
        p_result_summary: { partial: true, fetched_count: fetchedCount, candidate_count: candidateCount, inserted_count: insertedCount, rejected_count: rejectedCount }
      });
      if (finalizeError) finalizationError = finalizeError.message;
      else if (finalized !== true) finalizationError = "Source-run failure finalization did not confirm lease ownership.";
      if (finalizationError) console.error("USTDA source-run failure finalization failed:", finalizationError);
    }
    return Response.json({ error: message, finalization_error: finalizationError }, { status: 502, headers: cors });
  }
});
