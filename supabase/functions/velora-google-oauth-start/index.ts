import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { buildVeloraGoogleOAuthReturnUrl, encodeVeloraGoogleOAuthState } from "../_shared/google-oauth-return-target.ts";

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
const corsFor = (req: Request) => {
  const origin = req.headers.get("Origin") || "";
  return {
    "Access-Control-Allow-Origin": allowedOrigins.has(origin) ? origin : "https://odorhenry002.github.io",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin"
  };
};
const json = (req: Request, status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsFor(req), "Content-Type": "application/json" } });

async function sha(value: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(x => x.toString(16).padStart(2, "0")).join("");
}
const b64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));
const b64url = (bytes: Uint8Array) => b64(bytes).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsFor(req) });
  if (req.method !== "POST") return json(req, 405, { error: "POST required" });

  const requestOrigin = req.headers.get("Origin") || "";
  const returnTo = buildVeloraGoogleOAuthReturnUrl(requestOrigin);
  if (!returnTo) return json(req, 403, { error: "Origin not allowed" });

  const supabaseUrl = env("SUPABASE_URL");
  const googleClientId = env("GOOGLE_CLIENT_ID");
  if (!supabaseUrl || !publishableKey || !serviceKey || !googleClientId) {
    return json(req, 503, { error: "OAuth setup is incomplete. Configure the Google OAuth client ID and Supabase backend keys." });
  }

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json(req, 401, { error: "Sign-in required" });
  const userClient = createClient(supabaseUrl, publishableKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false }
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) return json(req, 401, { error: "Invalid session" });

  let body: Record<string, unknown>;
  try { body = await req.json(); }
  catch { return json(req, 400, { error: "Valid JSON required" }); }
  const organizationId = typeof body.organization_id === "string" ? body.organization_id : "";
  if (!/^[0-9a-f-]{36}$/i.test(organizationId)) return json(req, 400, { error: "Valid organization_id required" });

  const db = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });
  const { data: organization, error: organizationError } = await db.from("organizations")
    .select("id,owner_id")
    .eq("id", organizationId)
    .maybeSingle();
  if (organizationError || !organization || organization.owner_id !== userData.user.id) {
    return json(req, 403, { error: "Only the workspace owner can connect Gmail" });
  }

  const nonce = b64url(crypto.getRandomValues(new Uint8Array(32)));
  const state = encodeVeloraGoogleOAuthState(nonce, returnTo);
  const codeVerifier = b64url(crypto.getRandomValues(new Uint8Array(32)));
  const challengeDigest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(codeVerifier));
  const codeChallenge = b64url(new Uint8Array(challengeDigest));
  const { error: insertError } = await db.from("velora_google_oauth_states").insert({
    state_hash: await sha(state),
    user_id: userData.user.id,
    organization_id: organization.id,
    expected_email: "odorhenry56@gmail.com",
    code_verifier: codeVerifier,
    expires_at: new Date(Date.now() + 10 * 60 * 1000).toISOString()
  });
  if (insertError) return json(req, 500, { error: "Could not create secure OAuth state" });

  const redirectUri = env("GOOGLE_OAUTH_REDIRECT_URI") || `${supabaseUrl}/functions/v1/velora-google-oauth-callback`;
  const params = new URLSearchParams({
    client_id: googleClientId,
    redirect_uri: redirectUri,
    response_type: "code",
    scope: [
      "openid", "email",
      "https://www.googleapis.com/auth/gmail.send",
      "https://www.googleapis.com/auth/gmail.readonly"
    ].join(" "),
    access_type: "offline",
    prompt: "consent select_account",
    include_granted_scopes: "true",
    state,
    code_challenge: codeChallenge,
    code_challenge_method: "S256"
  });
  return json(req, 200, {
    authorization_url: "https://accounts.google.com/o/oauth2/v2/auth?" + params.toString(),
    redirect_uri: redirectUri,
    expected_account: "odorhenry56@gmail.com",
    scopes: ["openid", "email", "https://www.googleapis.com/auth/gmail.send", "https://www.googleapis.com/auth/gmail.readonly"],
    expires_in_seconds: 600
  });
});
