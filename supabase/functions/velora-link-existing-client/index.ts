import { createClient } from "npm:@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  const corsHeaders = veloraCorsHeaders(origin, "POST, OPTIONS");
  const reply = (status: number, body: Record<string, unknown>) => new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  if (!isAllowedVeloraOrigin(origin)) return reply(403, { error: "Origin not allowed" });
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply(405, { error: "Method not allowed" });

  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/, "");
  if (!token) return reply(401, { error: "Sign in is required." });
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return reply(503, { error: "Existing-account linking service is not configured." });

  const admin = createClient(url, serviceKey, { auth: { autoRefreshToken: false, persistSession: false } });
  const { data: authData, error: authError } = await admin.auth.getUser(token);
  const actor = authData.user;
  if (authError || !actor) return reply(401, { error: "Your sign-in session is invalid or expired." });

  let body: { invite_id?: string };
  try { body = await req.json(); } catch { return reply(400, { error: "Valid JSON is required." }); }
  const id = body.invite_id;
  if (!id || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(id)) {
    return reply(400, { error: "A valid invitation record ID is required." });
  }

  const { data: invite, error: readError } = await admin.from("client_onboarding_invites")
    .select("id,organization_id,client_id,contact_email,status,expires_at,notes")
    .eq("id", id).maybeSingle();
  if (readError || !invite) return reply(404, { error: "Invitation record not found." });
  const { data: member, error: memberError } = await admin.from("organization_members")
    .select("role").eq("organization_id", invite.organization_id).eq("user_id", actor.id).maybeSingle();
  if (memberError || !member || !["owner", "admin"].includes(member.role)) {
    return reply(403, { error: "Only an organisation owner or admin can link an existing customer account." });
  }
  if (invite.status !== "prepared") return reply(409, { error: "Only prepared invitations can be linked. Current status: " + invite.status });
  if (invite.expires_at && new Date(invite.expires_at).getTime() <= Date.now()) {
    await admin.from("client_onboarding_invites").update({ status: "expired" }).eq("id", id).eq("status", "prepared");
    return reply(410, { error: "This invitation has expired. Update its expiry and prepare it again." });
  }

  const { data: client, error: clientError } = await admin.from("clients")
    .select("id,organization_id").eq("id", invite.client_id).eq("organization_id", invite.organization_id).maybeSingle();
  if (clientError || !client) return reply(404, { error: "The customer profile could not be verified." });

  const { data: claim, error: claimError } = await admin.from("client_onboarding_invites")
    .update({ status: "linking", updated_at: new Date().toISOString() })
    .eq("id", id).eq("status", "prepared").select("id").maybeSingle();
  if (claimError || !claim) return reply(409, { error: "This invitation is already being processed. Refresh before retrying." });

  let matched: any = null;
  let searchComplete = false;
  for (let page = 1; page <= 20; page++) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage: 1000 });
    if (error) {
      await admin.from("client_onboarding_invites").update({ status: "prepared", updated_at: new Date().toISOString() }).eq("id", id).eq("status", "linking");
      return reply(502, { error: "Could not safely search existing accounts: " + error.message });
    }
    const users = data.users || [];
    matched = users.find((u: any) => (u.email || "").toLowerCase() === invite.contact_email.toLowerCase()) || null;
    if (matched) {
      searchComplete = true;
      break;
    }
    if (users.length < 1000) {
      searchComplete = true;
      break;
    }
  }
  if (!matched && !searchComplete) {
    await admin.from("client_onboarding_invites").update({ status: "prepared", updated_at: new Date().toISOString() }).eq("id", id).eq("status", "linking");
    return reply(503, { error: "The account search reached its 20,000-user safety limit. No conclusion was made about whether the account exists. Keep the invitation prepared and ask an administrator to reconcile the account before retrying." });
  }
  if (!matched) {
    await admin.from("client_onboarding_invites").update({ status: "prepared", updated_at: new Date().toISOString() }).eq("id", id).eq("status", "linking");
    return reply(404, { error: "No existing Velora account was found for this exact email. Keep the invitation prepared and use the Send invitation action if the customer needs a new account." });
  }
  if (!matched.email_confirmed_at) {
    await admin.from("client_onboarding_invites").update({ status: "prepared", updated_at: new Date().toISOString() }).eq("id", id).eq("status", "linking");
    return reply(409, { error: "An account exists for this email but its email is not confirmed. Ask the customer to complete account verification before linking." });
  }

  const { error: accessError } = await admin.from("client_portal_access").upsert({
    organization_id: invite.organization_id, client_id: invite.client_id,
    user_id: matched.id, enabled: true, created_by: actor.id,
  }, { onConflict: "organization_id,client_id,user_id" });
  if (accessError) {
    await admin.from("client_onboarding_invites").update({ status: "prepared", updated_at: new Date().toISOString() }).eq("id", id).eq("status", "linking");
    return reply(500, { error: "Could not link portal access: " + accessError.message });
  }

  const { error: stateError } = await admin.from("client_onboarding_invites").update({
    status: "linked", invited_user_id: matched.id, updated_at: new Date().toISOString(),
    notes: [invite.notes, "Linked to an existing confirmed Velora account by an organisation administrator. No invitation email sent."].filter(Boolean).join("\n"),
  }).eq("id", id).eq("status", "linking");
  if (stateError) return reply(500, { error: "Portal access may be linked but invitation status did not update. Do not repeat the operation until an administrator reconciles it.", linked_user_id: matched.id });
  return reply(200, { success: true, message: "Existing confirmed account linked to this customer portal. No email was sent.", linked_user_id: matched.id });
});
