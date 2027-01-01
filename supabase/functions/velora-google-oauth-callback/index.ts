import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { decodeVeloraGoogleOAuthState, validateVeloraGoogleOAuthReturnUrl } from "../_shared/google-oauth-return-target.ts";

const env = (key: string) => Deno.env.get(key) || "";
const secretKeys = (() => { try { return JSON.parse(env("SUPABASE_SECRET_KEYS") || "{}"); } catch { return {}; } })();
const serviceKey = env("SUPABASE_SERVICE_ROLE_KEY") || env("SUPABASE_SECRET_KEY") || secretKeys.default || "";
const EXPECTED_GMAIL_ACCOUNT = "odorhenry56@gmail.com";
const redirect = (status: string, returnTo?: string | null) => {
  const safeReturnTo = returnTo ? validateVeloraGoogleOAuthReturnUrl(returnTo) : null;
  const target = new URL(safeReturnTo ||
    env("VELORA_ACTION_CENTRE_URL") ||
    "https://velora-intelligence-site.vercel.app/action-control-centre.html");
  target.searchParams.set("gmail_oauth", status);
  return Response.redirect(target.toString(), 303);
};

async function sha(value: string) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return [...new Uint8Array(digest)].map(x => x.toString(16).padStart(2, "0")).join("");
}
const b64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));

async function encrypt(value: string, keyText: string) {
  const raw = Uint8Array.from(atob(keyText), c => c.charCodeAt(0));
  if (raw.length !== 32) throw new Error("GMAIL_TOKEN_ENCRYPTION_KEY must be base64-encoded 32-byte key");
  const key = await crypto.subtle.importKey("raw", raw, { name: "AES-GCM" }, false, ["encrypt"]);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode(value));
  return { ciphertext: b64(new Uint8Array(ciphertext)), iv: b64(iv) };
}

Deno.serve(async (req: Request) => {
  if (req.method !== "GET") return new Response("GET required", { status: 405 });
  const requestUrl = new URL(req.url);
  const code = requestUrl.searchParams.get("code");
  const state = requestUrl.searchParams.get("state");
  const oauthError = requestUrl.searchParams.get("error");
  const statePayload = state ? decodeVeloraGoogleOAuthState(state) : null;
  if (oauthError || !code || !state) return redirect("failed", statePayload?.returnTo);
  if (!statePayload) return new Response("OAuth state payload is invalid. Return to Velora and start again.", { status: 400 });
  const returnTo = statePayload.returnTo;

  const supabaseUrl = env("SUPABASE_URL");
  const googleClientId = env("GOOGLE_CLIENT_ID");
  const googleClientSecret = env("GOOGLE_CLIENT_SECRET");
  const encryptionKey = env("GMAIL_TOKEN_ENCRYPTION_KEY");
  if (!supabaseUrl || !serviceKey || !googleClientId || !googleClientSecret || !encryptionKey) {
    return new Response("Velora Gmail OAuth is not fully configured. Check the server-side Google OAuth and encryption secrets.", { status: 503 });
  }

  const db = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });
  const { data: pending, error: stateError } = await db.from("velora_google_oauth_states")
    .select("*")
    .eq("state_hash", await sha(state))
    .is("consumed_at", null)
    .gt("expires_at", new Date().toISOString())
    .maybeSingle();
  if (stateError || !pending) return redirect("state_invalid", returnTo);
  if (String(pending.expected_email || "").toLowerCase() !== EXPECTED_GMAIL_ACCOUNT) return redirect("wrong_account", returnTo);
  if (!pending.code_verifier || String(pending.code_verifier).length < 43 || String(pending.code_verifier).length > 128) return redirect("invalid_pkce", returnTo);

  // Atomically consume the one-time state before exchanging the authorization code.
  const { data: claimed, error: claimError } = await db.from("velora_google_oauth_states")
    .update({ consumed_at: new Date().toISOString() })
    .eq("id", pending.id)
    .is("consumed_at", null)
    .select("id")
    .maybeSingle();
  if (claimError || !claimed) return redirect("state_already_used", returnTo);

  const callback = env("GOOGLE_OAUTH_REDIRECT_URI") || `${supabaseUrl}/functions/v1/velora-google-oauth-callback`;
  const tokenResponse = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      code, client_id: googleClientId, client_secret: googleClientSecret,
      redirect_uri: callback, grant_type: "authorization_code", code_verifier: String(pending.code_verifier)
    })
  });
  const tokenData = await tokenResponse.json();
  if (!tokenResponse.ok || !tokenData.access_token) return redirect("token_exchange_failed", returnTo);

  const profileResponse = await fetch("https://www.googleapis.com/oauth2/v2/userinfo", {
    headers: { Authorization: `Bearer ${tokenData.access_token}` }
  });
  const profile = await profileResponse.json();
  if (!profileResponse.ok || String(profile.email || "").toLowerCase() !== String(pending.expected_email).toLowerCase()) {
    return redirect("wrong_account", returnTo);
  }
  if (!tokenData.refresh_token) return redirect("missing_refresh_token", returnTo);

  const granted = String(tokenData.scope || "").split(" ").filter(Boolean);
  const required = [
    "https://www.googleapis.com/auth/gmail.send",
    "https://www.googleapis.com/auth/gmail.readonly"
  ];
  if (!required.every(scope => granted.includes(scope))) return redirect("missing_scopes", returnTo);

  let encrypted;
  try { encrypted = await encrypt(tokenData.refresh_token, encryptionKey); }
  catch { return new Response("Encryption configuration error. No token was stored.", { status: 503 }); }

  const { error: saveError } = await db.from("velora_gmail_connections").upsert({
    organization_id: pending.organization_id,
    user_id: pending.user_id,
    email: profile.email,
    google_user_id: profile.id || null,
    refresh_token_ciphertext: encrypted.ciphertext,
    refresh_token_iv: encrypted.iv,
    scopes: granted,
    connection_status: "connected",
    connected_at: new Date().toISOString(),
    updated_at: new Date().toISOString()
  }, { onConflict: "organization_id,email" });
  if (saveError) return new Response("Could not securely store Gmail connection. No connection was activated.", { status: 500 });

  // Audit failure must not undo a successfully stored connection.
  const { error: auditError } = await db.from("velora_action_audit").insert({
    organization_id: pending.organization_id,
    actor_id: pending.user_id,
    event_type: "gmail_oauth_connected",
    details: { email: profile.email, scopes: granted }
  });
  if (auditError) console.error("Gmail connection audit insert failed:", auditError.message);

  return redirect("connected", returnTo);
});
