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

  const reason = String(body.reason || "").slice(0, 1000);
  // One database transaction stamps the owner decision and appends its audit event.
  // The RPC rechecks the approver's owner/admin role while holding the task row lock.
  const { data: decision, error: decisionError } = await admin.rpc("velora_decide_automation_job_approval", {
    p_job_id: job.id,
    p_approver_id: authData.user.id,
    p_approve: body.approve,
    p_reason: reason || null,
  });
  if (decisionError || !decision?.ok) {
    return reply({
      error: decisionError?.message || "Task state changed; refresh and try again.",
    }, decisionError?.code === "42501" ? 403 : 409);
  }

  return reply({ ok: true, status: decision.status, decided_at: decision.decided_at });
});