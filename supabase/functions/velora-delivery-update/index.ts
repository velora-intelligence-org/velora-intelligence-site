import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";
const _secretKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const _publishableKeys = (() => { try { return JSON.parse(Deno.env.get("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const _publishable = Deno.env.get("SUPABASE_ANON_KEY") || Deno.env.get("SUPABASE_PUBLISHABLE_KEY") || _publishableKeys.default || "";
const _secret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || Deno.env.get("SUPABASE_SECRET_KEY") || _secretKeys.default || "";





function httpsUrl(value: unknown): string | null {
  if (typeof value !== "string" || !value.trim()) return null;
  try {
    const u = new URL(value.trim());
    return u.protocol === "https:" ? u.toString() : null;
  } catch { return null; }
}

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
  if (!url || !anon || !serviceKey) return json({ error: "Backend credentials are not configured." }, 503);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign-in required." }, 401);
  const userClient = createClient(url, anon, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false, autoRefreshToken: false } });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) return json({ error: "Session is invalid or expired." }, 401);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON body." }, 400); }
  const organizationId = String(body.organization_id || "");
  const recordId = String(body.portfolio_record_id || "");
  const action = String(body.action || "");
  if (!/^[0-9a-f-]{36}$/i.test(organizationId) || !/^[0-9a-f-]{36}$/i.test(recordId)) return json({ error: "Valid workspace and portfolio record IDs are required." }, 400);
  const allowed = new Set(["mark_delivered", "record_acceptance", "request_revision", "record_feedback", "record_publication_consent"]);
  if (!allowed.has(action)) return json({ error: "Unsupported action." }, 400);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: org, error: orgError } = await admin.from("organizations").select("id, owner_id").eq("id", organizationId).maybeSingle();
  if (orgError || !org || org.owner_id !== userData.user.id) return json({ error: "Only the workspace owner can update delivery records." }, 403);

  const { data: record, error: recordError } = await admin.from("client_portfolio_records").select("*").eq("id", recordId).eq("organization_id", organizationId).maybeSingle();
  if (recordError || !record) return json({ error: "Portfolio record not found." }, 404);

  const patch: Record<string, unknown> = { updated_at: new Date().toISOString() };
  let eventType = "";
  let message = "";
  const details: Record<string, unknown> = { portfolio_record_id: recordId, action };

  if (action === "mark_delivered") {
    if (record.delivery_status !== "in_progress" && record.delivery_status !== "rework") return json({ error: "Only in-progress or rework items can be marked delivered." }, 409);
    const evidence = httpsUrl(body.evidence_url);
    if (!evidence) return json({ error: "A valid HTTPS delivery evidence link is required." }, 400);
    patch.delivery_status = "delivered";
    patch.delivery_date = new Date().toISOString().slice(0, 10);
    patch.delivered_at = new Date().toISOString();
    patch.evidence_url = evidence;
    eventType = "client_deliverable_marked_delivered";
    message = "Owner recorded delivery with an evidence link; client acceptance is not implied.";
    details.evidence_url = evidence;
  } else if (action === "record_acceptance") {
    if (record.delivery_status !== "delivered") return json({ error: "Acceptance can only be recorded after delivery." }, 409);
    const evidence = httpsUrl(body.acceptance_evidence_url);
    if (!evidence) return json({ error: "A separate HTTPS client acceptance evidence link is required." }, 400);
    patch.delivery_status = "accepted";
    patch.accepted_at = new Date().toISOString();
    patch.client_acceptance_evidence_url = evidence;
    eventType = "client_acceptance_recorded";
    message = "Owner recorded client acceptance against separate evidence; no acceptance was inferred.";
    details.acceptance_evidence_url = evidence;
  } else if (action === "request_revision") {
    if (record.delivery_status !== "delivered") return json({ error: "Revision can only be recorded against a delivered item." }, 409);
    const notes = String(body.revision_notes || "").trim().slice(0, 10000);
    if (notes.length < 5) return json({ error: "Revision notes are required." }, 400);
    patch.delivery_status = "rework";
    patch.revision_notes = notes;
    eventType = "client_revision_requested";
    message = "Revision request recorded; item returned to rework.";
    details.revision_notes = notes;
  } else if (action === "record_feedback") {
    if (record.delivery_status !== "accepted") return json({ error: "Feedback can only be attached after acceptance is recorded." }, 409);
    const feedback = String(body.client_feedback || "").trim().slice(0, 10000);
    if (!feedback) return json({ error: "Client feedback is required." }, 400);
    patch.client_feedback = feedback;
    if (body.client_rating !== undefined && body.client_rating !== null && body.client_rating !== "") {
      const rating = Number(body.client_rating);
      if (!Number.isInteger(rating) || rating < 1 || rating > 5) return json({ error: "Rating must be an integer from 1 to 5." }, 400);
      patch.client_rating = rating;
    }
    eventType = "client_feedback_recorded";
    message = "Client feedback recorded by workspace owner; source should be retained.";
    details.client_rating = patch.client_rating ?? null;
  } else if (action === "record_publication_consent") {
    if (record.delivery_status !== "accepted") return json({ error: "Publication permission can only be recorded after acceptance." }, 409);
    const evidence = httpsUrl(body.consent_evidence_url);
    if (!evidence) return json({ error: "A separate HTTPS publication-consent evidence link is required." }, 400);
    patch.permission_to_publish = true;
    patch.publication_consent_evidence_url = evidence;
    eventType = "client_publication_consent_recorded";
    message = "Explicit publication permission recorded with separate evidence.";
    details.consent_evidence_url = evidence;
  }

  const { data: updated, error: updateError } = await admin.from("client_portfolio_records")
    .update(patch).eq("id", recordId).eq("organization_id", organizationId)
    .select("id, project_title, delivery_status, delivery_date, delivered_at, accepted_at, evidence_url, client_acceptance_evidence_url, revision_notes, client_feedback, client_rating, permission_to_publish, publication_consent_evidence_url, updated_at").single();
  if (updateError || !updated) return json({ error: "Could not update delivery record.", detail: updateError?.message || "No row updated." }, 500);

  if (record.source_job_id) {
    const { error: eventError } = await admin.from("automation_job_events").insert({
      organization_id: organizationId, job_id: record.source_job_id, actor_id: userData.user.id,
      event_type: eventType, message, details,
    });
    if (eventError) return json({ ok: true, updated, warning: "Record updated, but audit event could not be written: " + eventError.message }, 200);
  }
  return json({ ok: true, updated, note: "This records the owner's evidence-backed entry only. Velora has not independently contacted the client or verified the evidence link." });
});