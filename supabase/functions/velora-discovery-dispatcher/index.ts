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
    const requestBody = await req.json().catch(() => ({}));
    const mode = requestBody?.mode === "retry_due" ? "retry_due" : "all";
    let selected = [...IMPORTERS].map(item => ({ item, attempt: 1 }));
    if (mode === "retry_due") {
      const { data: recent, error } = await admin.from("sector_source_runs").select("importer_key,status,attempt_number,next_retry_at,created_at")
        .eq("organization_id", organizationId).in("importer_key", IMPORTERS.map(x => x.key)).order("created_at", { ascending: false }).limit(100);
      if (error) throw error;
      const latest = new Map<string, any>();
      for (const row of recent ?? []) if (!latest.has(row.importer_key)) latest.set(row.importer_key, row);
      const now = Date.now();
      selected = IMPORTERS.flatMap(item => {
        const previous = latest.get(item.key);
        if (!previous || !["failed", "partial"].includes(previous.status) || !previous.next_retry_at || Date.parse(previous.next_retry_at) > now || Number(previous.attempt_number) >= 5) return [];
        return [{ item, attempt: Number(previous.attempt_number) + 1 }];
      });
      if (!selected.length) return json({ ok: true, organization_id: organizationId, trigger: "manual_retry_check", importer_count: 0, results: [], note: "No failed or partial importer is currently due for retry. Retry is capped at five attempts per failure chain." });
    }

    const results = await Promise.all(selected.map(x => runImporter(x.item, token, PUBLIC_KEY, organizationId, userData.user.id, admin, x.attempt)));
    const succeeded = results.filter(r => r.status === "succeeded").length;
    const partial = results.filter(r => r.status === "partial").length;
    const failed = results.filter(r => r.status === "failed" || r.status === "not_started").length;
    return json({
      ok: failed === 0, organization_id: organizationId, trigger: mode === "retry_due" ? "manual_retry" : "manual_authenticated",
      importer_count: results.length, succeeded, partial, failed, results,
      note: "Run history and retry timing are recorded. Retry is manually triggered, not yet scheduled. Imported listings remain unverified; check eligibility and deadlines on original sources. No applications, bids, outreach or contracts are submitted."
    }, failed === results.length ? 502 : 200);
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : "Discovery dispatch failed." }, 500);
  }
});