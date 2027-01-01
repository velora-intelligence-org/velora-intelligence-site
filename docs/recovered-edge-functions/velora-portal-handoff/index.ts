import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-site.netlify.app","https://velora-intelligence-site.vercel.app",
]);
const cors = {
  "Access-Control-Allow-Origin": "https://odorhenry002.github.io",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const reply = (body: unknown, status = 200, origin = "") =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      ...cors,
      "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io",
      "Content-Type": "application/json",
    },
  });

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  if (req.method === "OPTIONS") return new Response("ok", { headers: { ...cors, "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io" } });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405, origin);
  if (origin && !allowedOrigins.has(origin)) return reply({ error: "Origin not allowed" }, 403, origin);

  const projectUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY");
  if (!projectUrl || !anonKey) return reply({ error: "Service configuration unavailable" }, 503, origin);
  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Sign in is required" }, 401, origin);

  const supabase = createClient(projectUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: authData, error: authError } = await supabase.auth.getUser();
  if (authError || !authData.user) return reply({ error: "Your session is invalid. Sign in again." }, 401, origin);
  const userId = authData.user.id;

  let body: { organization_id?: string; application_id?: string };
  try { body = await req.json(); } catch { return reply({ error: "Invalid JSON body" }, 400, origin); }
  const orgId = String(body.organization_id || "");
  const appId = String(body.application_id || "");
  const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
  if (!uuid.test(orgId) || !uuid.test(appId)) return reply({ error: "Workspace and application IDs are required" }, 400, origin);

  const { data: app, error: appError } = await supabase.from("job_applications")
    .select("id,organization_id,created_by,role_title,organisation,country,source_url,status,application_route,tailored_cv_draft,cover_letter_draft,application_draft")
    .eq("id", appId).eq("organization_id", orgId).maybeSingle();
  if (appError || !app) return reply({ error: "Application was not found or you do not have access" }, 404, origin);
  if (app.created_by !== userId) return reply({ error: "Only the application owner can create its portal handoff" }, 403, origin);
  if (app.status !== "Ready for review") return reply({ error: "Prepare and review the application pack before opening a portal handoff" }, 409, origin);
  if (!app.application_draft || !app.tailored_cv_draft || !app.cover_letter_draft) {
    return reply({ error: "The tailored CV, cover letter, and application draft must all be ready first" }, 409, origin);
  }

  let target: URL;
  try { target = new URL(String(app.source_url || "")); } catch { return reply({ error: "The original official listing URL is missing or invalid" }, 422, origin); }
  if (target.protocol !== "https:" || target.username || target.password) {
    return reply({ error: "Only secure HTTPS listing links can be opened" }, 422, origin);
  }
  if (target.hostname.length > 253 || !target.hostname.includes(".")) {
    return reply({ error: "The listing host is invalid" }, 422, origin);
  }

  const { data: existing, error: existingError } = await supabase.from("velora_application_portal_handoffs")
    .select("id,state,official_url,expires_at")
    .eq("application_id", appId).in("state", ["prepared", "awaiting_user", "opened"])
    .order("created_at", { ascending: false }).limit(1).maybeSingle();
  if (existingError) return reply({ error: "Could not check existing handoff: " + existingError.message }, 500, origin);

  let handoffId = existing?.id;
  let state = existing?.state;
  if (existing && existing.official_url !== target.toString()) {
    return reply({ error: "An active handoff already exists for a different portal URL. Close or expire it before creating another." }, 409, origin);
  }
  if (!existing) {
    const { data: inserted, error: insertError } = await supabase.from("velora_application_portal_handoffs")
      .insert({
        organization_id: orgId,
        application_id: appId,
        initiated_by: userId,
        provider_name: "Manual official-portal handoff",
        official_url: target.toString(),
        state: "awaiting_user",
        question_snapshot: [],
        evidence: {
          source: "job_applications.source_url",
          source_host: target.hostname,
          prepared_pack_present: true,
          portal_questions_capture: "not_yet_captured",
          final_submission_requires_user: true,
        },
        expires_at: new Date(Date.now() + 7 * 24 * 60 * 60 * 1000).toISOString(),
      })
      .select("id,state")
      .single();
    if (insertError || !inserted) return reply({ error: "Could not create portal handoff: " + (insertError?.message || "unknown error") }, 500, origin);
    handoffId = inserted.id;
    state = inserted.state;
  }

  return reply({
    handoff_id: handoffId,
    state,
    official_url: target.toString(),
    employer: app.organisation,
    role: app.role_title,
    country: app.country,
    tailored_cv: app.tailored_cv_draft,
    cover_letter: app.cover_letter_draft,
    application_draft: app.application_draft,
    portal_questions: [],
    instruction: "Open the official listing, capture any live application-form questions, and review every answer and attachment. Velora has not submitted anything. You must personally complete declarations, signatures, and the final submit action.",
    final_submission_by_user: true,
  }, 200, origin);
});