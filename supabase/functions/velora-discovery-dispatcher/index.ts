import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { classifyProtectedImporterResult, hasDiscoveryPermission } from "./protected-importer.ts";

const PROJECT_URL = "https://gecptrxvdjwdtlktmmry.supabase.co";
const PUBLIC_KEY = Deno.env.get("SUPABASE_ANON_KEY") ?? Deno.env.get("SUPABASE_PUBLISHABLE_KEY") ?? "";
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? (() => {
  try { const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}"); return keys.default ?? ""; } catch { return ""; }
})();
const SCHEDULER_KEY = (() => { try { return String(JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}").velora_scheduler ?? ""); } catch { return ""; } })();
const ORG_ID = "fe577b61-ce5a-4a47-9663-32cf9a19b2d7";
const ORIGIN = "https://velora-intelligence-site.vercel.app";
const PROTECTED_IMPORTERS = {
  ted: { slug: "velora-scheduled-ted-discovery" },
  worldbank: { slug: "velora-scheduled-worldbank-discovery" }
} as const;
const IMPORTERS = [
  { key: "ted", name: "TED Europe public procurement Search API", slug: PROTECTED_IMPORTERS.ted.slug },
  { key: "worldbank", name: "World Bank Group Procurement Notice dataset", slug: PROTECTED_IMPORTERS.worldbank.slug },
  { key: "ustda", name: "USTDA public trade leads feed", slug: "velora-public-feed-import" },
  { key: "remote_jobs", name: "Velora remote-work public feeds", slug: "velora-freelance-opportunity-import" }
] as const;
const cors = { "Access-Control-Allow-Origin": ORIGIN, "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info", "Access-Control-Allow-Methods": "POST, OPTIONS", "Vary": "Origin" };
const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

function count(payload: any, keys: string[]): number {
  for (const key of keys) { const value = Number(payload?.[key]); if (Number.isFinite(value) && value >= 0) return Math.floor(value); }
  return 0;
}

async function runProtectedImporter(item: typeof IMPORTERS[number], organizationId: string, admin: any) {
  const protectedImporter = PROTECTED_IMPORTERS[item.key as keyof typeof PROTECTED_IMPORTERS];
  if (!protectedImporter) return null;
  if (!SCHEDULER_KEY) return { importer: item.key, status: "not_started", error: "Protected importer credential is unavailable; no legacy endpoint was called." };
  if (organizationId !== ORG_ID) return { importer: item.key, status: "not_started", error: "Protected importer organization does not match the configured Velora organization." };

  try {
    const response = await fetch(PROJECT_URL + "/functions/v1/" + protectedImporter.slug, {
      method: "POST",
      headers: { "apikey": SCHEDULER_KEY, "Content-Type": "application/json" },
      body: JSON.stringify({ trigger_type: "manual_authenticated" }),
      signal: AbortSignal.timeout(120000)
    });
    const raw = await response.text();
    let payload: any;
    try { payload = JSON.parse(raw); } catch { payload = { message: raw.slice(0, 1200) }; }
    // Validate the HTTP envelope before looking up the run. The shared classifier
    // requires a finalized ledger row, so calling it with a null row here would
    // incorrectly reject every otherwise-valid success response.
    // World Bank currently uses HTTP 409 for an intentional, no-fetch skip.
    // Accept only an explicit successful skip envelope; errors remain failures.
    if (payload?.ok === true && payload?.skipped === true && !payload?.error) {
      return { importer: item.key, status: "skipped", reason: String(payload?.reason ?? "Protected importer skipped this run.") };
    }
    if (!response.ok || payload?.ok !== true || payload?.error) {
      return { importer: item.key, status: "failed", error: String(payload?.error ?? payload?.message ?? "Protected importer request failed."), response: payload };
    }
    if (typeof payload?.run_id !== "string" || !payload.run_id) {
      return { importer: item.key, status: "failed", error: "Protected importer did not return a finalized run ID.", response: payload };
    }
    const { data: run, error: ledgerError } = await admin.from("sector_source_runs")
      .select("id,status,result_summary")
      .eq("id", payload.run_id).eq("organization_id", ORG_ID).eq("importer_key", item.key)
      .maybeSingle();
    if (ledgerError) throw ledgerError;
    const confirmation = classifyProtectedImporterResult(response.ok, payload, run);
    if (confirmation.status !== "succeeded") {
      return { importer: item.key, status: "failed", run_id: payload.run_id, error: confirmation.reason };
    }
    return {
      importer: item.key, status: "succeeded", run_id: run.id,
      fetched: count(payload, ["notices_returned", "records_returned"]),
      candidates: count(payload, ["valid_records"]),
      inserted: count(payload, ["inserted"]),
      duplicates: count(payload, ["duplicates_or_existing"])
    };
  } catch (error) {
    return { importer: item.key, status: "failed", error: error instanceof Error ? error.message : String(error) };
  }
}

async function runImporter(item: typeof IMPORTERS[number], token: string, apiKey: string, organizationId: string, userId: string, admin: any, attemptNumber: number) {
  const protectedResult = await runProtectedImporter(item, organizationId, admin);
  if (protectedResult) return protectedResult;
  const idempotencyKey = crypto.randomUUID() + ":" + item.key + ":" + attemptNumber;
  const startedAt = new Date().toISOString();
  const { data: run, error: insertError } = await admin.from("sector_source_runs").insert({
    organization_id: organizationId, source_name: item.name, importer_key: item.key,
    trigger_type: attemptNumber > 1 ? "retry" : "manual", status: "running",
    idempotency_key: idempotencyKey, attempt_number: attemptNumber, started_at: startedAt, created_by: userId
  }).select("id").single();
  if (insertError || !run?.id) return { importer: item.key, status: "not_started", error: insertError?.message ?? "Could not create run record." };

  try {
    const response = await fetch(PROJECT_URL + "/functions/v1/" + item.slug, {
      method: "POST",
      headers: { "Authorization": "Bearer " + token, "apikey": apiKey, "Origin": ORIGIN, "Content-Type": "application/json" },
      body: JSON.stringify({}),
      signal: AbortSignal.timeout(75000)
    });
    const raw = await response.text();
    let payload: any;
    try { payload = JSON.parse(raw); } catch { payload = { message: raw.slice(0, 1200) }; }
    const failed = !response.ok || payload?.ok === false || Boolean(payload?.error);
    const feedErrors = Array.isArray(payload?.feeds) ? payload.feeds.filter((f: any) => f?.error).length : 0;
    const status = failed ? "failed" : feedErrors > 0 ? "partial" : "succeeded";
    const fetched = count(payload, ["notices_returned", "records_returned", "records_examined", "feed_items_examined", "fetched", "records_fetched"]);
    const candidates = count(payload, ["valid_records", "valid_records_found", "valid_recent_unique", "unique_fresh_nonrestricted", "records_examined"]);
    const inserted = count(payload, ["new_records_saved", "newly_saved"]);
    const duplicates = count(payload, ["duplicates_or_existing", "duplicates_or_existing_records", "duplicates_or_filtered", "existing_or_filtered"]);
    const errorSummary = failed ? String(payload?.error ?? payload?.message ?? ("Importer returned HTTP " + response.status)).slice(0, 2000) : feedErrors ? feedErrors + " upstream feed(s) failed." : null;
    const backoffMinutes = Math.min(360, 15 * Math.pow(2, Math.max(0, attemptNumber - 1)));
    const { error: updateError } = await admin.from("sector_source_runs").update({
      status, fetched_count: fetched, candidate_count: candidates, inserted_count: inserted,
      duplicate_count: duplicates, rejected_count: Math.max(0, candidates - inserted - duplicates),
      error_count: failed ? 1 : feedErrors, error_summary: errorSummary,
      result_summary: { http_status: response.status, response: payload },
      completed_at: new Date().toISOString(), updated_at: new Date().toISOString(),
      next_retry_at: failed || feedErrors ? new Date(Date.now() + backoffMinutes * 60000).toISOString() : null
    }).eq("id", run.id);
    if (updateError) return { importer: item.key, status, run_id: run.id, warning: "Run ledger update failed: " + updateError.message, response: payload };
    return { importer: item.key, status, run_id: run.id, attempt: attemptNumber, fetched, candidates, inserted, duplicates, error: errorSummary, retry_after_minutes: failed || feedErrors ? backoffMinutes : null };
  } catch (error) {
    const message = error instanceof Error ? error.message : String(error);
    const backoffMinutes = Math.min(360, 15 * Math.pow(2, Math.max(0, attemptNumber - 1)));
    await admin.from("sector_source_runs").update({
      status: "failed", error_count: 1, error_summary: message.slice(0, 2000),
      completed_at: new Date().toISOString(), updated_at: new Date().toISOString(),
      next_retry_at: new Date(Date.now() + backoffMinutes * 60000).toISOString()
    }).eq("id", run.id);
    return { importer: item.key, status: "failed", run_id: run.id, attempt: attemptNumber, error: message, retry_after_minutes: backoffMinutes };
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required." }, 405);
  if (req.headers.get("origin") !== ORIGIN) return json({ error: "Origin not allowed." }, 403);
  if (!PUBLIC_KEY || !SERVICE_KEY) return json({ error: "Server-side Supabase credentials are not configured." }, 503);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ error: "A signed-in Velora session is required." }, 401);
  const token = auth.slice(7);
  const userDb = createClient(PROJECT_URL, PUBLIC_KEY, { auth: { persistSession: false, autoRefreshToken: false }, global: { headers: { Authorization: auth } } });
  const { data: userData, error: userError } = await userDb.auth.getUser(token);
  if (userError || !userData.user) return json({ error: "Session could not be authenticated." }, 401);
  const admin = createClient(PROJECT_URL, SERVICE_KEY, { auth: { persistSession: false, autoRefreshToken: false } });

  try {
    // Resolve only the configured Velora workspace. Never fall back to the
    // user's first/oldest membership or accept membership without operator rights.
    const { data: org, error: orgError } = await admin.from("organizations")
      .select("id,name,owner_id").eq("id", ORG_ID).maybeSingle();
    if (orgError) throw orgError;
    const { data: membership, error: membershipError } = await admin.from("organization_members")
      .select("role").eq("organization_id", ORG_ID).eq("user_id", userData.user.id).maybeSingle();
    if (membershipError) throw membershipError;
    if (!hasDiscoveryPermission(org, membership, userData.user.id, ORG_ID)) {
      return json({ error: "Velora workspace owner or administrator permission required for manual discovery." }, 403);
    }
    const organizationId = ORG_ID;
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
    const skipped = results.filter(r => r.status === "skipped").length;
    const failed = results.filter(r => r.status === "failed" || r.status === "not_started").length;
    const discoveryStatus = failed > 0
      ? (succeeded + partial > 0 ? "partial" : "failed")
      : (succeeded + partial > 0 ? "succeeded" : "skipped");
    return json({
      ok: failed === 0, discovery_status: discoveryStatus, organization_id: organizationId, trigger: mode === "retry_due" ? "manual_retry" : "manual_authenticated",
      importer_count: results.length, succeeded, partial, skipped, failed, results,
      note: "Run history and retry timing are recorded. Retry is manually triggered, not yet scheduled. Imported listings remain unverified; check eligibility and deadlines on original sources. No applications, bids, outreach or contracts are submitted."
    }, failed === results.length ? 502 : 200);
  } catch (error) {
    return json({ error: error instanceof Error ? error.message : "Discovery dispatch failed." }, 500);
  }
});