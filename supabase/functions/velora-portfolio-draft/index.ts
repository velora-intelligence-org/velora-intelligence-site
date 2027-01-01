import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";


Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return json({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);
  

  const url = Deno.env.get("SUPABASE_URL");


  const anon = _publishable;
  const serviceKey = _secret;
  if (!url || !anon || !serviceKey) return json({ error: "Portfolio backend credentials are not configured." }, 503);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign-in required." }, 401);
  const userClient = createClient(url, anon, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) return json({ error: "Session is invalid or expired." }, 401);

  let body: { organization_id?: string; job_id?: string; client_id?: string | null };
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON body." }, 400); }
  const organizationId = String(body.organization_id || "");
  const jobId = String(body.job_id || "");
  if (!/^[0-9a-f-]{36}$/i.test(organizationId) || !/^[0-9a-f-]{36}$/i.test(jobId)) {
    return json({ error: "A valid workspace and completed job are required." }, 400);
  }

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: org, error: orgError } = await admin.from("organizations")
    .select("id, owner_id").eq("id", organizationId).maybeSingle();
  if (orgError || !org || org.owner_id !== userData.user.id) return json({ error: "Only the workspace owner can create portfolio drafts." }, 403);

  const { data: job, error: jobError } = await admin.from("automation_jobs")
    .select("id, organization_id, created_by, job_type, title, instructions, output, status")
    .eq("id", jobId).eq("organization_id", organizationId).maybeSingle();
  if (jobError || !job) return json({ error: "Job not found in this workspace." }, 404);
  if (job.status !== "completed") return json({ error: "Only completed jobs can be added to the portfolio review queue." }, 409);

  const output = job.output && typeof job.output === "object" ? job.output as Record<string, unknown> : {};
  const deliverable = typeof output.output === "string" ? output.output.trim() : "";
  if (!deliverable || output.human_review_required !== true ||
      output.deliverable_status !== "draft_ready_for_human_review") {
    return json({ error: "This job does not contain a qualifying AI draft. No portfolio record was created." }, 409);
  }

  let clientId: string | null = null;
  let clientName: string | null = null;
  if (body.client_id) {
    if (!/^[0-9a-f-]{36}$/i.test(body.client_id)) return json({ error: "Invalid client ID." }, 400);
    const { data: client, error: clientError } = await admin.from("clients")
      .select("id, name").eq("id", body.client_id).eq("organization_id", organizationId).maybeSingle();
    if (clientError || !client) return json({ error: "Client not found in this workspace." }, 404);
    clientId = client.id;
    clientName = client.name;
  }

  const { data: existing } = await admin.from("client_portfolio_records")
    .select("id, project_title, delivery_status, permission_to_publish, source_job_id")
    .eq("organization_id", organizationId).eq("source_job_id", jobId).maybeSingle();
  if (existing) return json({ ok: true, created: false, portfolio_record: existing, note: "This job is already linked to a portfolio review record." });

  const record = {
    organization_id: organizationId,
    source_job_id: jobId,
    client_id: clientId,
    created_by: userData.user.id,
    client_display_name: clientName,
    project_title: String(job.title).slice(0, 240),
    service_category: String(job.job_type).slice(0, 120),
    problem_statement: String(job.instructions || "").slice(0, 12000),
    agreed_scope: String(job.instructions || "").slice(0, 12000),
    deliverables_summary: deliverable.slice(0, 30000),
    delivery_status: "in_progress",
    repeat_business: false,
    permission_to_publish: false,
  };
  const { data: created, error: insertError } = await admin.from("client_portfolio_records")
    .insert(record).select("id, project_title, delivery_status, permission_to_publish, source_job_id").single();
  if (insertError) {
    if (insertError.code === "23505") {
      const { data: raced } = await admin.from("client_portfolio_records")
        .select("id, project_title, delivery_status, permission_to_publish, source_job_id")
        .eq("organization_id", organizationId).eq("source_job_id", jobId).maybeSingle();
      if (raced) return json({ ok: true, created: false, portfolio_record: raced });
    }
    return json({ error: "Could not create portfolio review record.", detail: insertError.message }, 500);
  }

  await admin.from("automation_job_events").insert({
    organization_id: organizationId,
    job_id: jobId,
    actor_id: userData.user.id,
    event_type: "portfolio_review_record_created",
    message: "AI draft linked to an internal portfolio review record; not marked delivered, accepted, or publishable.",
    details: { portfolio_record_id: created.id, permission_to_publish: false, delivery_status: "in_progress" },
  });

  return json({
    ok: true,
    created: true,
    portfolio_record: created,
    note: "Internal review record created only. Client delivery, acceptance, testimonials, outcomes, and publication require separate evidence and explicit permission.",
  }, 201);
});