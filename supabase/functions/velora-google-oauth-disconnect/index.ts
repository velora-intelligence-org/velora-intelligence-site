import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const env = (key: string) => Deno.env.get(key) || "";
const secretKeys = (() => { try { return JSON.parse(env("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const publishableKeys = (() => { try { return JSON.parse(env("SUPABASE_PUBLISHABLE_KEYS") || "{}"); } catch { return {}; } })();
const publishableKey = env("SUPABASE_ANON_KEY") || env("SUPABASE_PUBLISHABLE_KEY") || publishableKeys.default || "";
const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY") || env("SUPABASE_SECRET_KEY") || secretKeys.default || "";
const allowedOrigins = new Set([
  "https://odorhenry002.github.io",
  "https://velora-intelligence-org.github.io",
  "https://velora-intelligence-site.netlify.app",
  "https://velora-intelligence-site.vercel.app"
]);
const cors = (req: Request) => {
  const origin = req.headers.get("Origin") || "";
  return {
    "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin"
  };
};
const json = (req: Request, body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors(req), "Content-Type": "application/json", "Cache-Control": "no-store" } });
function decode64(value: string) {
  return Uint8Array.from(atob(value), c => c.charCodeAt(0));
}
Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors(req) });
  if (req.method !== "POST") return json(req, { error: "POST required" }, 405);
  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json(req, { error: "Sign in to Velora first." }, 401);
  if (!env("SUPABASE_URL") || !publishableKey || !serviceKey) return json(req, { error: "Backend configuration unavailable." }, 503);
  const userClient = createClient(env("SUPABASE_URL"), publishableKey, {
    global: { headers: { Authorization: authorization } }, auth: { persistSession: false, autoRefreshToken: false }
  });
  const { data: userData, error: userError } = await userClient.auth.getUser(authorization.slice(7));
  if (userError || !userData.user) return json(req, { error: "Your Velora session is invalid or expired." }, 401);
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json(req, { error: "Valid JSON required." }, 400); }
  const organizationId = String(body.organization_id || "");
  if (!/^[0-9a-f-]{36}$/i.test(organizationId)) return json(req, { error: "Valid organization_id required." }, 400);
  const db = createClient(env("SUPABASE_URL"), serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: org, error: orgError } = await db.from("organizations").select("id,owner_id").eq("id", organizationId).maybeSingle();
  if (orgError || !org || org.owner_id !== userData.user.id) return json(req, { error: "Only the workspace owner can revoke Gmail access." }, 403);
  const { data: connection, error: connectionError } = await db.from("velora_gmail_connections").select("*")
    .eq("organization_id", organizationId).eq("email", "odorhenry56@gmail.com").eq("connection_status", "connected").maybeSingle();
  if (connectionError) return json(req, { error: "Could not read the Gmail connection." }, 500);
  if (!connection) return json(req, { error: "No active Gmail connection exists." }, 404);
  const keyText = env("GMAIL_TOKEN_ENCRYPTION_KEY");
  if (!keyText) return json(req, { error: "Gmail encryption configuration is unavailable." }, 503);
  let refreshToken = "";
  try {
    const keyBytes = decode64(keyText);
    if (keyBytes.length !== 32) throw new Error("Invalid key length");
    const key = await crypto.subtle.importKey("raw", keyBytes, { name: "AES-GCM" }, false, ["decrypt"]);
    const clear = await crypto.subtle.decrypt({ name: "AES-GCM", iv: decode64(connection.refresh_token_iv) }, key, decode64(connection.refresh_token_ciphertext));
    refreshToken = new TextDecoder().decode(clear);
  } catch {
    return json(req, { error: "Stored Gmail token could not be decrypted. Local credentials were not deleted." }, 503);
  }
  const revoke = await fetch("https://oauth2.googleapis.com/revoke", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ token: refreshToken }),
    signal: AbortSignal.timeout(15000),
    redirect: "error"
  });
  if (!revoke.ok) return json(req, { error: "Google did not confirm token revocation (HTTP " + revoke.status + "). Local credentials were retained; retry or revoke access in Google Account security settings." }, 502);
  const { error: deleteError } = await db.from("velora_gmail_connections").delete().eq("id", connection.id);
  if (deleteError) return json(req, { error: "Google confirmed revocation, but Velora could not delete the local encrypted token. Contact the workspace owner for cleanup." }, 500);
  const { data: registry } = await db.from("velora_platform_account_registry").select("id,metadata")
    .eq("organization_id", organizationId).eq("provider_key", "google_gmail").maybeSingle();
  if (registry) {
    await db.from("velora_platform_account_registry").update({
      connection_status: "revoked",
      last_connection_check_at: new Date().toISOString(),
      last_error: null,
      metadata: { ...(registry.metadata || {}), api_status: "revoked", permission_review_status: "revoked", revoked_at: new Date().toISOString() },
      updated_at: new Date().toISOString()
    }).eq("id", registry.id);
  }
  await db.from("velora_action_audit").insert({
    organization_id: organizationId,
    actor_id: userData.user.id,
    event_type: "gmail_oauth_revoked",
    details: { email: "odorhenry56@gmail.com", provider_revocation_confirmed: true, local_encrypted_credentials_deleted: true }
  });
  return json(req, { ok: true, provider_revocation_confirmed: true, local_credentials_deleted: true, message: "Google revoked Velora's Gmail refresh token and Velora deleted its local encrypted copy." });
});