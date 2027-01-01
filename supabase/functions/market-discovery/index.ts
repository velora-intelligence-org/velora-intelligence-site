import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";


const ALLOWED_ORIGINS = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-org.github.io",
  "https://velora-intelligence-site.vercel.app",
  "https://velora-intelligence-site.netlify.app"
]);
const isAllowedOrigin = (origin: string) =>
  ALLOWED_ORIGINS.has(origin) ||
  /^https:\/\/velora-intelligence-site-[a-z0-9-]+-odorhenry64-5242\.vercel\.app$/.test(origin) ||
  /^https:\/\/deploy-preview-\d+--velora-intelligence-site\.netlify\.app$/.test(origin);
const corsHeaders = (origin: string) => ({
  "Access-Control-Allow-Origin": isAllowedOrigin(origin) ? origin : "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin"
});
const json = (body: unknown, status = 200, origin = "") =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders(origin), "Content-Type": "application/json" } });

async function tedRequest(body: Record<string, unknown>) {
  const response = await fetch("https://api.ted.europa.eu/v3/notices/search", {
    method: "POST",
    headers: { "Content-Type": "application/json", "Accept": "application/json" },
    body: JSON.stringify(body)
  });
  const raw = await response.text();
  let payload: any;
  try { payload = JSON.parse(raw); } catch { payload = { raw: raw.slice(0, 1500) }; }
  return { response, payload };
}

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const respond = (body: unknown, status = 200) => json(body, status, origin);
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders(origin) });
  if (req.method !== "POST") return respond({ error: "Method not allowed" }, 405);
  if (!isAllowedOrigin(origin)) return respond({ error: "Origin not allowed" }, 403);

  const url = Deno.env.get("SUPABASE_URL");
  const anon = _publishable;
  if (!url || !anon) return respond({ error: "Supabase function configuration is incomplete." }, 503);
  const auth = req.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) return respond({ error: "Sign in is required." }, 401);

  const supabase = createClient(url, anon, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false }
  });
  const { data: userData, error: userError } = await supabase.auth.getUser();
  if (userError || !userData.user) return respond({ error: "Your session is invalid or expired. Sign in again." }, 401);

  let body: { organization_id?: string; keyword?: string; limit?: number };
  try { body = await req.json(); } catch { return respond({ error: "Invalid JSON request." }, 400); }
  const organizationId = String(body.organization_id || "");
  const keyword = String(body.keyword || "").trim().replace(/[\\"]/g, " ").replace(/\s+/g, " ");
  const limit = Math.min(20, Math.max(1, Number(body.limit || 10)));
  if (!/^[0-9a-f-]{36}$/i.test(organizationId)) return respond({ error: "Select a valid workspace." }, 400);
  if (keyword.length < 2 || keyword.length > 100) return respond({ error: "Enter a search term between 2 and 100 characters." }, 400);

  const { data: membership, error: memberError } = await supabase.from("organization_members")
    .select("organization_id").eq("organization_id", organizationId).eq("user_id", userData.user.id).maybeSingle();
  if (memberError || !membership) return respond({ error: "You do not have access to this workspace." }, 403);

  // TED Expert Search uses the ~ operator for full-text matching.
  const expertQuery = 'FT~("' + keyword + '")';
  const common = {
    query: expertQuery,
    scope: "ACTIVE",
    paginationMode: "PAGE_NUMBER",
    page: 1
  };

  try {
    // Validate the expert query first so syntax errors are reported clearly.
    const syntax = await tedRequest({
      ...common,
      fields: ["publication-number"],
      limit: 1,
      checkQuerySyntax: true
    });
    if (!syntax.response.ok) {
      return respond({
        error: "TED rejected the search query (HTTP " + syntax.response.status + ").",
        ted_status: syntax.response.status,
        ted_detail: syntax.payload
      }, 502);
    }

    const result = await tedRequest({
      ...common,
      fields: [
        "publication-number",
        "notice-title",
        "buyer-name",
        "buyer-country",
        "publication-date",
        "deadline-date-lot"
      ],
      limit,
      checkQuerySyntax: false
    });
    if (!result.response.ok) {
      return respond({
        error: "TED Search API returned HTTP " + result.response.status + ".",
        ted_status: result.response.status,
        ted_detail: result.payload
      }, 502);
    }

    const results = Array.isArray(result.payload?.notices)
      ? result.payload.notices
      : (Array.isArray(result.payload?.results) ? result.payload.results : []);
    return respond({
      source: "TED — Tenders Electronic Daily",
      source_url: "https://ted.europa.eu/en/",
      query: expertQuery,
      total: Number(result.payload?.totalNoticeCount ?? result.payload?.total ?? result.payload?.totalResults ?? results.length),
      count: results.length,
      results,
      retrieved_at: new Date().toISOString(),
      note: "Published EU procurement notices only. Check the original notice for eligibility, deadlines, amendments and submission instructions."
    });
  } catch (error) {
    return respond({
      error: "Could not complete the TED Search API request.",
      detail: error instanceof Error ? error.message : String(error)
    }, 502);
  }
});