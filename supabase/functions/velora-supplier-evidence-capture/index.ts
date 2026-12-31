import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";

const PROJECT_URL = "https://gecptrxvdjwdtlktmmry.supabase.co";
const PUBLIC_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? (() => {
  try { const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); return keys.default ?? ""; } catch { return ""; }
})();
Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return json({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required." }, 405);
  
  if (!PUBLIC_KEY || !SERVICE_KEY) return json({ error: "Server-side Supabase credentials are not configured." }, 503);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ error: "A signed-in Velora session is required." }, 401);
  const token = auth.slice(7);
  const userDb = createClient(PROJECT_URL, PUBLIC_KEY, { auth: { persistSession: false, autoRefreshToken: false }, global: { headers: { Authorization: auth } } });
  const { data: userData, error: userError } = await userDb.auth.getUser(token);
  if (userError || !userData.user) return json({ error: "Session could not be authenticated." }, 401);
  const admin = createClient(PROJECT_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

  try {
    const { data: memberships, error: membershipError } = await userDb.from("organization_members")
      .select("organization_id, organizations(name)").eq("user_id", userData.user.id).order("created_at", { ascending: true });
    if (membershipError) throw membershipError;
    if (!memberships?.length) return json({ error: "No organisation membership found." }, 403);
    const membership = memberships.find((m: any) => String(m.organizations?.name ?? "").trim() === "VELORA INTELLIGENCE") ?? memberships[0];
    const organizationId = membership.organization_id;
    const body = await req.json().catch(() => ({}));
    const requestId = clean(body?.request_id, 80) || null;
    const candidates = Array.isArray(body?.candidates) ? body.candidates : [];
    if (!candidates.length || candidates.length > 50) return json({ error: "Provide between 1 and 50 supplier evidence candidates." }, 400);
    let sourcingRequest: any = null;
    if (requestId) {
      const { data, error } = await admin.from("supplier_sourcing_requests").select("id,product_or_service,specification,item_key,target_country,organization_id").eq("id", requestId).eq("organization_id", organizationId).maybeSingle();
      if (error) throw error;
      if (!data) return json({ error: "Sourcing request not found in this workspace." }, 404);
      sourcingRequest = data;
    }
    const results = [];
    for (const raw of candidates) {
      const supplierName = clean(raw?.supplier_name, 240);
      const sourceName = clean(raw?.source_name, 180);
      const sourceUrl = safeUrl(raw?.source_url, true);
      const websiteUrl = raw?.website_url ? safeUrl(raw.website_url) : "";
      const excerpt = clean(raw?.evidence_excerpt, 2000);
      const evidenceType = clean(raw?.evidence_type, 60);
      const categories = Array.isArray(raw?.product_categories) ? [...new Set(raw.product_categories.map((x: unknown) => clean(x, 100)).filter(Boolean))].slice(0, 20) : [];
      const country = clean(raw?.country, 100) || null;
      const sector = clean(raw?.sector, 60);
      if (!supplierName || !sourceName || !sourceUrl || websiteUrl === null || !excerpt || !EVIDENCE_TYPES.has(evidenceType) || !SECTORS.has(sector)) {
        results.push({ supplier_name: supplierName || null, status: "rejected", reason: "Missing required fields, invalid HTTPS URL, or unsupported evidence type." });
        continue;
      }
      const candidate = { supplier_name: supplierName, evidence_excerpt: excerpt, product_categories: categories, country };
      const scored = scoreCandidate(candidate, sourcingRequest);
      scored.explanation.sector = sector;
      const normalizedUrl = sourceUrl.toLowerCase().replace(/\/$/, "");
      const duplicateKey = await digest([supplierName.toLowerCase(), normalizedUrl].join("|"));
      const row = {
        organization_id: organizationId, request_id: requestId, supplier_name: supplierName, country,
        website_url: websiteUrl || null, source_name: sourceName, source_url: sourceUrl,
        source_published_at: raw?.source_published_at && !Number.isNaN(Date.parse(raw.source_published_at)) ? new Date(raw.source_published_at).toISOString() : null,
        captured_at: new Date().toISOString(), evidence_excerpt: excerpt, evidence_type: evidenceType,
        product_categories: categories, match_score: scored.total, match_explanation: scored.explanation,
        review_status: "unreviewed", duplicate_key: duplicateKey, created_by: userData.user.id
      };
      const { data, error } = await admin.from("supplier_discovery_candidates").upsert(row, { onConflict: "organization_id,duplicate_key", ignoreDuplicates: true }).select("id").maybeSingle();
      if (error) {
        results.push({ supplier_name: supplierName, status: "failed", reason: error.message });
      } else if (data?.id) {
        results.push({ supplier_name: supplierName, status: "inserted", candidate_id: data.id, sector, match_score: scored.total });
      } else {
        results.push({ supplier_name: supplierName, status: "duplicate", match_score: scored.total });
      }
    }
    const inserted = results.filter(x => x.status === "inserted").length;
    const rejected = results.filter(x => x.status === "rejected").length;
    const duplicates = results.filter(x => x.status === "duplicate").length;
    const failed = results.filter(x => x.status === "failed").length;
    return json({ ok: failed === 0, organization_id: organizationId, request_id: requestId, received: candidates.length, inserted, duplicates, rejected, failed, results, note: "Evidence is stored as an unreviewed candidate. The service does not crawl third-party sites, verify supplier claims, contact suppliers, or submit bids. Confirm source terms, supplier identity, sanctions, capability and eligibility before promotion." }, failed === candidates.length ? 502 : 200);
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : "Supplier evidence capture failed." }, 500);
  }
});