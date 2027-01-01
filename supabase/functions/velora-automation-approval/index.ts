import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";


Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return reply({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);
  

  const url = Deno.env.get("SUPABASE_URL");


  const anon = _publishable;
  const secret = _secret;
  if (!url || !anon || !secret) return reply({ error: "Approval service credentials are not configured." }, 503);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Sign-in required." }, 401);
  const userClient = createClient(url, anon, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false, autoRefreshToken: false } });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return reply({ error: "Session invalid or expired." }, 401);

  let body: { job_id?: string; approve?: boolean; reason?: string };
  try { body = await req.json(); } catch { return reply({ error: "Invalid JSON body." }, 400); }
  if (!/^[0-9a-f-]{36}$/i.test(String(body.job_id || "")) || typeof body.approve !== "boolean") {
    return reply({ error: "A valid job ID and approval decision are required." }, 400);
  }

  const admin = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: job, error: jobError } = await admin.from("automation_jobs")
    .select("id,organization_id,status,requires_human_approval,approval_reason")
    .eq("id", body.job_id).maybeSingle();
  if (jobError || !job) return reply({ error: "Task not found." }, 404);
  const { data: org, error: orgError } = await admin.from("organizations")
    .select("id,owner_id").eq("id", job.organization_id).maybeSingle();
  const { data: membership } = await admin.from("organization_members")
    .select("role").eq("organization_id", job.organization_id).eq("user_id", authData.user.id).maybeSingle();
  const allowed = !!org && (org.owner_id === authData.user.id || ["owner", "admin"].includes(String(membership?.role || "").toLowerCase()));
  if (orgError || !allowed) return reply({ error: "Workspace owner or administrator permission required." }, 403);
  if (!job.requires_human_approval || job.status !== "waiting_human") return reply({ error: "Task is not waiting for human approval." }, 409);

  const newStatus = body.approve ? "queued" : "cancelled";
  const timestamp = new Date().toISOString();
  const reason = String(body.reason || "").slice(0, 1000);
  const { data: updated, error: updateError } = await admin.from("automation_jobs").update({
    status: newStatus,
    approved_by: body.approve ? authData.user.id : null,
    approved_at: body.approve ? timestamp : null,
    approval_reason: body.approve ? job.approval_reason : (reason || "Rejected by workspace approver"),
    available_at: body.approve ? timestamp : undefined,
    updated_at: timestamp,
  }).eq("id", job.id).eq("status", "waiting_human").select("id,status").maybeSingle();
  if (updateError || !updated) return reply({ error: updateError?.message || "Task state changed; refresh and try again." }, 409);

  const { error: eventError } = await admin.from("automation_job_events").insert({
    organization_id: job.organization_id,
    job_id: job.id,
    actor_id: authData.user.id,
    event_type: body.approve ? "approved" : "rejected",
    message: body.approve ? "Human approval granted; task returned to queue" : "Human approval rejected; task cancelled",
    details: { reason: reason || null },
  });
  if (eventError) return reply({ error: "Decision saved, but audit event write failed: " + eventError.message }, 500);

  return reply({ ok: true, status: updated.status, decided_at: timestamp });
});