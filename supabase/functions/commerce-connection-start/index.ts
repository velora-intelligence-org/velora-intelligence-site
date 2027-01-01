import { authorizeWorkspaceConnection } from "../_shared/commerce-connection-start-auth.ts";
import { writeAuthorizationStartedAudit } from "../_shared/commerce-connection-start-audit.ts";

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const ORIGIN = "https://odorhenry002.github.io";
const cors = {
  "Access-Control-Allow-Origin": ORIGIN,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Vary": "Origin",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });

function readKey(name: string): string {
  const direct = Deno.env.get(name);
  if (direct) return direct;
  return "";
}
function secretKey(): string {
  const direct = readKey("SUPABASE_SECRET_KEY") || readKey("SUPABASE_SERVICE_ROLE_KEY");
  if (direct) return direct;
  try {
    const keys = JSON.parse(readKey("SUPABASE_SECRET_KEYS") || "{}");
    return String(keys.default || "");
  } catch { return ""; }
}
function publishableKey(): string {
  const direct = readKey("SUPABASE_PUBLISHABLE_KEY") || readKey("SUPABASE_ANON_KEY");
  if (direct) return direct;
  try {
    const keys = JSON.parse(readKey("SUPABASE_PUBLISHABLE_KEYS") || "{}");
    return String(keys.default || "");
  } catch { return ""; }
}
async function sha256(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(b => b.toString(16).padStart(2, "0")).join("");
}
function randomState(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return [...bytes].map(b => b.toString(16).padStart(2, "0")).join("");
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST required." }, 405);
  if (req.headers.get("origin") !== ORIGIN) return json({ error: "Origin not allowed." }, 403);

  const supabaseUrl = readKey("SUPABASE_URL");
  const pub = publishableKey();
  const secret = secretKey();
  if (!supabaseUrl || !pub || !secret) return json({ error: "Supabase backend configuration is incomplete." }, 503);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Sign in to Velora first." }, 401);
  const userClient = createClient(supabaseUrl, pub, {
    auth: { persistSession: false, autoRefreshToken: false },
    global: { headers: { Authorization: authorization } },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser(authorization.slice(7));
  if (userError || !userData.user) return json({ error: "Your session is invalid or expired. Sign in again." }, 401);

  let body: any;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON body." }, 400); }
  const provider = String(body?.provider || "").trim().toLowerCase();
  const organizationId = String(body?.organization_id || "").trim();
  if (provider !== "shopify") return json({ error: "This authorization endpoint currently supports Shopify only." }, 400);
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(organizationId)) {
    return json({ error: "A valid Velora workspace ID is required." }, 400);
  }

  const shopInput = String(body?.shop_domain || "").trim().toLowerCase();
  const shopDomain = shopInput.replace(/^https?:\/\//, "").replace(/\/$/, "");
  if (!/^[a-z0-9][a-z0-9-]*\.myshopify\.com$/.test(shopDomain)) {
    return json({ error: "Enter the Shopify store domain in the form your-store.myshopify.com." }, 400);
  }

  const clientId = readKey("SHOPIFY_CLIENT_ID");
  if (Deno.env.get("COMMERCE_SHOPIFY_CALLBACK_READY") !== "true") {
    return json({
      error: "Shopify callback validation and secure token storage are not deployed yet. Authorization is intentionally disabled.",
      setup_required: true,
      callback_ready: false,
      required_next: "Deploy and verify the callback endpoint, HMAC validation, one-time state consumption, expiring-token handling, and Vault storage before enabling merchant authorization."
    }, 424);
  }
  if (!clientId) {
    return json({
      error: "Shopify app credentials are not configured yet. No authorization was started.",
      setup_required: true,
      required_secret: "SHOPIFY_CLIENT_ID",
      callback_url: supabaseUrl.replace(/\/$/, "") + "/functions/v1/commerce-connection-callback",
      next_step: "Create/register the Velora Shopify app, set its allowed callback URL, then add SHOPIFY_CLIENT_ID and SHOPIFY_CLIENT_SECRET in Supabase Edge Function Secrets. Never paste the client secret into chat or browser code."
    }, 424);
  }

  const admin = createClient(supabaseUrl, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  const authorizationDecision = await authorizeWorkspaceConnection(organizationId, userData.user.id, {
    findOrganization: async (id) => {
      const { data, error } = await admin.from("organizations")
        .select("id, owner_id").eq("id", id).maybeSingle();
      return { data, error };
    },
    findMembership: async (orgId, userId) => {
      const { data, error } = await admin.from("organization_members")
        .select("role").eq("organization_id", orgId).eq("user_id", userId).maybeSingle();
      return { data, error };
    },
  });
  if (authorizationDecision === "not_found") return json({ error: "Workspace not found." }, 404);
  if (authorizationDecision !== "allowed") return json({ error: "Only this workspace's owner or an administrator can connect a marketplace." }, 403);

  const redirectUri = supabaseUrl.replace(/\/$/, "") + "/functions/v1/commerce-connection-callback";
  const state = randomState();
  const stateHash = await sha256(state);
  const scopes = ["read_products", "read_inventory"];
  const { error: insertError } = await admin.schema("private").from("commerce_oauth_states").insert({
    state_hash: stateHash,
    organization_id: organizationId,
    user_id: userData.user.id,
    provider: "shopify",
    shop_domain: shopDomain,
    redirect_uri: redirectUri,
    requested_scopes: scopes,
    expires_at: new Date(Date.now() + 10 * 60 * 1000).toISOString(),
  });
  if (insertError) return json({ error: "Could not create a secure authorization session." }, 500);

  try {
    await writeAuthorizationStartedAudit(
      async () => {
        const { error } = await admin.schema("private").from("commerce_integration_audit").insert({
          organization_id: organizationId,
          actor_user_id: userData.user.id,
          event_type: "authorization_started",
          outcome: "pending",
          details: { provider: "shopify", shop_domain: shopDomain, scopes, expires_in_seconds: 600 }
        });
        return { error };
      },
      async () => {
        const { error } = await admin.schema("private").from("commerce_oauth_states")
          .delete().eq("state_hash", stateHash).is("consumed_at", null);
        return { error };
      },
    );
  } catch (error) {
    console.error("Shopify authorization audit failed; authorization was blocked.", error);
    return json({ error: "Could not record the authorization audit. No authorization URL was issued." }, 500);
  }

  const authorize = new URL("https://" + shopDomain + "/admin/oauth/authorize");
  authorize.searchParams.set("client_id", clientId);
  authorize.searchParams.set("scope", scopes.join(","));
  authorize.searchParams.set("redirect_uri", redirectUri);
  authorize.searchParams.set("state", state);
  return json({
    ok: true,
    provider,
    shop_domain: shopDomain,
    authorization_url: authorize.toString(),
    requested_scopes: scopes,
    state_expires_in_seconds: 600,
    note: "Authorization has not completed. Tokens will only be stored after the callback's state and provider signature are validated."
  });
});