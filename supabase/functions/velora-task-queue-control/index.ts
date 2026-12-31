import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";


const SECTORS = new Set(["real_estate","aviation","energy","construction","technology","finance","agriculture","healthcare","transport","maritime","manufacturing","mining","telecoms","education","professional_services","hospitality","public_sector"]);
const TYPES = new Set(["research","opportunity_screen","application_draft","proposal_draft","software_build","code_review","website_build","cloud_task","cybersecurity_defensive","data_analysis","document_creation","quality_assurance","client_delivery","client_follow_up","reporting","price_comparison","deal_negotiation","supplier_sourcing","real_estate_analysis","aviation_analysis","logistics_planning","compliance_review","market_research","business_development","investment_screening","grant_screening","procurement_bid_screening","manufacturing_sourcing","maritime_sourcing","energy_project_screening"]);
const FORCE_APPROVAL = new Set(["application_draft","proposal_draft","client_delivery","client_follow_up","deal_negotiation","business_development","investment_screening","grant_screening","procurement_bid_screening"]);

Deno.serve(async (req) => {
  const origin = req.headers.get("origin") || "";
  const cors = veloraCorsHeaders(origin, "POST, OPTIONS");
  const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return reply({ error: "Origin not allowed" }, 403);
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return reply({ error: "POST required." }, 405);
  const url = Deno.env.get("SUPABASE_URL");


  const anon = _publishable;
  const secret = _secret;
  if (!url || !anon || !secret) return reply({ error: "Queue service credentials are not configured." }, 503);
  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Sign-in required." }, 401);
  const userClient = createClient(url, anon, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false, autoRefreshToken: false } });
  const { data: authData, error: authError } = await userClient.auth.getUser();
  if (authError || !authData.user) return reply({ error: "Session invalid or expired." }, 401);
  let body: any;
  try { body = await req.json(); } catch { return reply({ error: "Invalid JSON." }, 400); }
  const organizationId = String(body.organization_id || "");
  if (!/^[0-9a-f-]{36}$/i.test(organizationId)) return reply({ error: "Valid workspace required." }, 400);

  const admin = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: org, error: orgError } = await admin.from("organizations").select("id,owner_id").eq("id", organizationId).maybeSingle();
  const { data: membership } = await admin.from("organization_members").select("role").eq("organization_id", organizationId).eq("user_id", authData.user.id).maybeSingle();
  const role = String(membership?.role || "").toLowerCase();
  const allowed = !!org && (org.owner_id === authData.user.id || ["owner","admin"].includes(role));
  if (orgError || !allowed) return reply({ error: "Workspace owner or administrator permission required." }, 403);

  const action = String(body.action || "list");
  if (action === "list") {
    const limit = Math.min(Math.max(Number(body.limit) || 40, 1), 100);
    let query = admin.from("automation_jobs").select("id,job_type,title,sector,task_family,status,priority,requires_human_approval,attempts,max_attempts,available_at,last_error,created_at,updated_at,completed_at,output,source_opportunity_id").eq("organization_id", organizationId).order("created_at", { ascending: false }).limit(limit);
    if (body.status && ["queued","running","waiting_human","completed","failed","cancelled"].includes(String(body.status))) query = query.eq("status", body.status);
    if (body.sector && SECTORS.has(String(body.sector))) query = query.eq("sector", body.sector);
    const { data, error } = await query;
    if (error) return reply({ error: error.message }, 500);
    return reply({ ok: true, jobs: data || [] });
  }

  if (action === "create") {
    const title = String(body.title || "").trim().slice(0,240);
    const instructions = String(body.instructions || "").trim().slice(0,20000);
    const jobType = String(body.job_type || "research");
    const sector = body.sector ? String(body.sector) : null;
    if (title.length < 3 || instructions.length < 1) return reply({ error: "Task title and instructions are required." }, 400);
    if (!TYPES.has(jobType)) return reply({ error: "Unsupported task type." }, 400);
    if (sector && !SECTORS.has(sector)) return reply({ error: "Unsupported sector." }, 400);
    const requiresApproval = FORCE_APPROVAL.has(jobType) || body.requires_human_approval === true;
    const idempotency = String(body.idempotency_key || crypto.randomUUID()).slice(0,160);
    const { data: existing } = await admin.from("automation_jobs").select("id,status").eq("organization_id",organizationId).eq("idempotency_key",idempotency).maybeSingle();
    if (existing) return reply({ ok:true, duplicate:true, job:existing });
    const sourceId = body.source_opportunity_id && /^[0-9a-f-]{36}$/i.test(String(body.source_opportunity_id)) ? String(body.source_opportunity_id) : null;
    if (sourceId) {
      const { data: opportunity, error: opportunityError } = await admin.from("sector_opportunities").select("id").eq("id",sourceId).eq("organization_id",organizationId).maybeSingle();
      if (opportunityError || !opportunity) return reply({ error:"Linked opportunity was not found in this workspace." },400);
    }
    const inputRefs = Array.isArray(body.input_refs) ? body.input_refs.slice(0,20) : [];
    const { data: job, error } = await admin.from("automation_jobs").insert({
      organization_id:organizationId, created_by:authData.user.id, job_type:jobType, title, instructions,
      input_refs:inputRefs, output:{}, status:requiresApproval?"waiting_human":"queued", priority:Math.min(Math.max(Number(body.priority)||50,1),100),
      requires_human_approval:requiresApproval, approval_reason:requiresApproval?"Human approval required before task processing.":null,
      idempotency_key:idempotency, attempts:0, max_attempts:Math.min(Math.max(Number(body.max_attempts)||3,1),10),
      available_at:new Date().toISOString(), sector, task_family:String(body.task_family||jobType).slice(0,80), source_opportunity_id:sourceId
    }).select("id,job_type,title,sector,status,requires_human_approval,created_at").single();
    if (error) return reply({ error:error.message },500);
    const { error: eventError } = await admin.from("automation_job_events").insert({ organization_id:organizationId, job_id:job.id, actor_id:authData.user.id, event_type:requiresApproval?"approval_requested":"queued", message:requiresApproval?"Task created and held for human approval.":"Task added to the internal work queue.", details:{ sector, job_type:jobType, source_opportunity_id:sourceId } });
    if (eventError) return reply({ error:"Task saved but audit event failed: "+eventError.message, job },500);
    return reply({ ok:true, job });
  }

  const jobId = String(body.job_id || "");
  if (!/^[0-9a-f-]{36}$/i.test(jobId)) return reply({ error:"Valid task ID required." },400);
  const { data: job, error: jobError } = await admin.from("automation_jobs").select("id,organization_id,status,attempts,max_attempts").eq("id",jobId).eq("organization_id",organizationId).maybeSingle();
  if (jobError || !job) return reply({ error:"Task not found in this workspace." },404);

  if (action === "retry") {
    if (!["failed"].includes(job.status) || job.attempts >= job.max_attempts) return reply({ error:"Only failed tasks below their attempt limit can be retried." },409);
    const { data: updated, error } = await admin.from("automation_jobs").update({ status:"queued", available_at:new Date().toISOString(), locked_at:null, locked_by:null, last_error:null, updated_at:new Date().toISOString() }).eq("id",jobId).eq("status","failed").select("id,status,attempts,max_attempts").maybeSingle();
    if (error || !updated) return reply({ error:error?.message || "Task state changed; refresh." },409);
    await admin.from("automation_job_events").insert({ organization_id:organizationId, job_id:jobId, actor_id:authData.user.id, event_type:"retried", message:"Workspace administrator manually requeued failed task.", details:{ attempts:job.attempts } });
    return reply({ ok:true, job:updated });
  }
  if (action === "cancel") {
    if (!["queued","waiting_human"].includes(job.status)) return reply({ error:"Only queued or approval-waiting tasks can be cancelled." },409);
    const { data: updated, error } = await admin.from("automation_jobs").update({ status:"cancelled", updated_at:new Date().toISOString() }).eq("id",jobId).in("status",["queued","waiting_human"]).select("id,status").maybeSingle();
    if (error || !updated) return reply({ error:error?.message || "Task state changed; refresh." },409);
    await admin.from("automation_job_events").insert({ organization_id:organizationId, job_id:jobId, actor_id:authData.user.id, event_type:"cancelled", message:"Workspace administrator cancelled queued task.", details:{} });
    return reply({ ok:true, job:updated });
  }
  return reply({ error:"Unknown action." },400);
});