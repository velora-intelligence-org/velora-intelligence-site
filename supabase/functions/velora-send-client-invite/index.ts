import { createClient } from "npm:@supabase/supabase-js@2";
import { isAllowedVeloraOrigin, veloraCorsHeaders } from "../_shared/velora-cors.ts";

Deno.serve(async (req: Request) => {
  const origin = req.headers.get("origin") || "";
  const corsHeaders = veloraCorsHeaders(origin, "POST, OPTIONS");
  const reply = (status: number, body: Record<string, unknown>) => new Response(JSON.stringify(body), {
    status, headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
  if (!isAllowedVeloraOrigin(origin)) return reply(403, { error: "Origin not allowed" });
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply(405, { error: "Method not allowed" });

  const authHeader = req.headers.get("Authorization") || "";
  const token = authHeader.startsWith("Bearer ") ? authHeader.slice(7) : "";
  if (!token) return reply(401, { error: "Sign in is required." });

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceKey) {
    return reply(503, { error: "Invitation service is not configured. Ask an administrator to check Supabase function secrets." });
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  const { data: authData, error: authError } = await admin.auth.getUser(token);
  const actor = authData.user;
  if (authError || !actor) return reply(401, { error: "Your sign-in session is invalid or expired." });

  let payload: { invite_id?: string };
  try {
    payload = await req.json();
  } catch {
    return reply(400, { error: "A valid JSON request is required." });
  }
  const inviteId = payload.invite_id;
  if (!inviteId || !/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(inviteId)) {
    return reply(400, { error: "A valid invitation record ID is required." });
  }

  const { data: invitation, error: inviteReadError } = await admin
    .from("client_onboarding_invites")
    .select("id, organization_id, client_id, contact_name, contact_email, status, expires_at, notes")
    .eq("id", inviteId)
    .maybeSingle();
  if (inviteReadError || !invitation) return reply(404, { error: "Invitation record was not found." });

  const { data: membership, error: membershipError } = await admin
    .from("organization_members")
    .select("role")
    .eq("organization_id", invitation.organization_id)
    .eq("user_id", actor.id)
    .maybeSingle();
  if (membershipError || !membership || !["owner", "admin"].includes(membership.role)) {
    return reply(403, { error: "Only an organisation owner or admin can send customer invitations." });
  }

  if (invitation.status !== "prepared") {
    return reply(409, { error: "Only prepared invitation records can be sent. Current status: " + invitation.status });
  }
  if (invitation.expires_at && new Date(invitation.expires_at).getTime() <= Date.now()) {
    await admin.from("client_onboarding_invites").update({ status: "expired" }).eq("id", inviteId).eq("status", "prepared");
    return reply(410, { error: "This invitation draft has expired. Update its expiry and prepare it again." });
  }

  const { data: client, error: clientError } = await admin
    .from("clients")
    .select("id, name, organization_id")
    .eq("id", invitation.client_id)
    .eq("organization_id", invitation.organization_id)
    .maybeSingle();
  if (clientError || !client) return reply(404, { error: "The linked customer profile could not be verified." });

  const { data: claimed, error: claimError } = await admin
    .from("client_onboarding_invites")
    .update({ status: "sending", updated_at: new Date().toISOString() })
    .eq("id", inviteId)
    .eq("status", "prepared")
    .select("id")
    .maybeSingle();
  if (claimError || !claimed) {
    return reply(409, { error: "This invitation is already being processed or is no longer prepared. Refresh the invitation list before retrying." });
  }

  const pagesBasePath = origin === "https://odorhenry002.github.io" || origin === "https://velora-intelligence-org.github.io" ? "/velora-intelligence-site" : "";
  const redirectTo = new URL(pagesBasePath + "/customer-portal.html", origin).href;
  const { data: invited, error: sendError } = await admin.auth.admin.inviteUserByEmail(
    invitation.contact_email,
    {
      redirectTo,
      data: { customer_portal: true, customer_name: client.name },
    },
  );
  if (sendError || !invited.user) {
    await admin.from("client_onboarding_invites")
      .update({ status: "prepared", updated_at: new Date().toISOString() })
      .eq("id", inviteId)
      .eq("status", "sending");
    return reply(502, {
      error: sendError?.message || "Supabase Auth did not return the invited account.",
      hint: "If this email already has a Velora login, use the existing-account access-link workflow instead of sending a new invitation.",
    });
  }

  const { error: accessError } = await admin
    .from("client_portal_access")
    .upsert({
      organization_id: invitation.organization_id,
      client_id: invitation.client_id,
      user_id: invited.user.id,
      enabled: true,
      created_by: actor.id,
    }, { onConflict: "organization_id,client_id,user_id" });

  const { error: stateError } = await admin
    .from("client_onboarding_invites")
    .update({
      status: "sent",
      invited_user_id: invited.user.id,
      sent_at: new Date().toISOString(),
      updated_at: new Date().toISOString(),
      notes: accessError
        ? [invitation.notes, "Invitation email sent, but portal access linking failed: " + accessError.message].filter(Boolean).join("\n")
        : invitation.notes,
    })
    .eq("id", inviteId)
    .eq("status", "sending");

  if (accessError || stateError) {
    return reply(500, {
      error: "The invitation email may have been sent, but the portal access record did not finish saving. Do not send it again. An administrator must reconcile the invited account.",
      access_link_error: accessError?.message || null,
      invitation_state_error: stateError?.message || null,
      invited_user_id: invited.user.id,
    });
  }

  return reply(200, {
    success: true,
    message: "Customer invitation sent. Portal access is linked and will become usable after the customer completes the email confirmation.",
    invited_user_id: invited.user.id,
  });
});
