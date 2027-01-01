import {
  canonicalizeShopifyQuery,
  isShopifyAuthorizationDenied,
  isValidShopifyCallbackFields,
  hmacSha256Hex,
  safeHexEqual,
} from "./shopify-oauth.ts";

const CALLBACK_PATH = "/functions/v1/commerce-connection-callback";
const APP_RETURN_URL = "https://velora-intelligence-site.vercel.app/commerce-integrations.html";

type RpcResult = { data: any; error: any };
type AdminClient = { rpc: (name: string, args: Record<string, unknown>) => PromiseLike<RpcResult> };
export type ShopifyCallbackDependencies = {
  env: (name: string) => string;
  createAdmin: (url: string, key: string) => AdminClient;
  fetcher: typeof fetch;
  now: () => number;
};

function hex(bytes: Uint8Array): string {
  return [...bytes].map((b) => b.toString(16).padStart(2, "0")).join("");
}
async function sha256(value: string): Promise<string> {
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value))));
}
function callbackMessage(message: string, status = 400): Response {
  return new Response(
    `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Velora Shopify connection</title></head><body style="font:16px system-ui;max-width:640px;margin:12vh auto;padding:24px;color:#152235"><h1>Shopify connection not completed</h1><p>${message}</p><p>You can close this window and retry from Velora Commerce Integrations.</p></body></html>`,
    { status, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store", "Referrer-Policy": "no-referrer" } },
  );
}

export async function handleShopifyCallback(
  req: Request,
  deps: ShopifyCallbackDependencies,
): Promise<Response> {
  if (req.method !== "GET") return new Response("GET required.", { status: 405 });
  const supabaseUrl = deps.env("SUPABASE_URL").replace(/\/$/, "");
  const serviceKey = deps.env("SUPABASE_SECRET_KEY") || deps.env("SUPABASE_SERVICE_ROLE_KEY");
  let fallbackKey = "";
  if (!serviceKey) {
    try { fallbackKey = String(JSON.parse(deps.env("SUPABASE_SECRET_KEYS") || "{}").default || ""); }
    catch { fallbackKey = ""; }
  }
  const key = serviceKey || fallbackKey;
  const clientId = deps.env("SHOPIFY_CLIENT_ID");
  const clientSecret = deps.env("SHOPIFY_CLIENT_SECRET");
  if (!supabaseUrl || !key || !clientId || !clientSecret) {
    return callbackMessage("The server-side Shopify app configuration is incomplete. No merchant connection was created.", 503);
  }

  const params = new URL(req.url).searchParams;
  const shop = (params.get("shop") || "").toLowerCase();
  const state = params.get("state") || "";
  const code = params.get("code") || "";
  const suppliedHmac = params.get("hmac") || "";
  const timestamp = Number(params.get("timestamp") || "0");
  const nowSeconds = Math.floor(deps.now() / 1000);

  if (!isValidShopifyCallbackFields(params)) {
    return callbackMessage("The provider callback is missing required authorization fields.");
  }
  if (Math.abs(nowSeconds - timestamp) > 600) {
    return callbackMessage("The provider callback timestamp has expired. Restart authorization.");
  }

  const expectedHmac = await hmacSha256Hex(clientSecret, canonicalizeShopifyQuery(params));
  if (!safeHexEqual(suppliedHmac, expectedHmac)) {
    return callbackMessage("Shopify callback signature validation failed. No credentials were stored.", 401);
  }

  const redirectUri = supabaseUrl + CALLBACK_PATH;
  const admin = deps.createAdmin(supabaseUrl, key);
  const stateHash = await sha256(state);
  const { data: consumedStates, error: stateError } = await admin.rpc("velora_consume_shopify_oauth_state", {
    p_state_hash: stateHash,
    p_shop_domain: shop,
    p_redirect_uri: redirectUri,
  });
  const oauthState = Array.isArray(consumedStates) ? consumedStates[0] : null;
  if (stateError || !oauthState) {
    return callbackMessage("This authorization request is invalid, expired, or already used. Restart the connection from Velora.", 409);
  }

  if (isShopifyAuthorizationDenied(params)) {
    return callbackMessage("Shopify authorization was declined. No merchant credentials were requested or stored.", 403);
  }
  if (!code) return callbackMessage("Shopify did not return an authorization code.");

  let tokenData: any;
  try {
    const tokenResponse = await deps.fetcher(`https://${shop}/admin/oauth/access_token`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "Accept": "application/json" },
      body: JSON.stringify({ client_id: clientId, client_secret: clientSecret, code }),
      signal: AbortSignal.timeout(15000),
    });
    if (!tokenResponse.ok) {
      return callbackMessage("Shopify did not complete the token exchange. Restart authorization; no token was stored.", 502);
    }
    tokenData = await tokenResponse.json();
  } catch {
    return callbackMessage("Shopify token exchange failed or returned an unreadable response. Restart authorization.", 502);
  }

  const accessToken = String(tokenData?.access_token || "");
  const grantedScopes = String(tokenData?.scope || "").split(",").map((s: string) => s.trim()).filter(Boolean);
  const requestedScopes = Array.isArray(oauthState.requested_scopes) ? oauthState.requested_scopes : [];
  if (!accessToken || !requestedScopes.every((scope: string) => grantedScopes.includes(scope)) ||
      grantedScopes.some((scope: string) => !requestedScopes.includes(scope))) {
    return callbackMessage("Shopify did not grant exactly the requested read-only scopes. No connection was activated.", 403);
  }

  const accessExpiresAt = Number.isFinite(Number(tokenData?.expires_in))
    ? new Date(deps.now() + Number(tokenData.expires_in) * 1000).toISOString() : null;
  const refreshExpiresAt = Number.isFinite(Number(tokenData?.refresh_token_expires_in))
    ? new Date(deps.now() + Number(tokenData.refresh_token_expires_in) * 1000).toISOString() : null;
  const tokenSecret = JSON.stringify({
    provider: "shopify",
    token_type: "offline",
    access_token: accessToken,
    refresh_token: String(tokenData?.refresh_token || ""),
    access_expires_at: accessExpiresAt,
    refresh_expires_at: refreshExpiresAt,
    granted_scopes: grantedScopes,
    saved_at: new Date(deps.now()).toISOString(),
  });

  const { data: connectionId, error: finalizeError } = await admin.rpc("velora_finalize_shopify_oauth", {
    p_state_id: oauthState.id,
    p_shop_domain: shop,
    p_granted_scopes: grantedScopes,
    p_token_secret: tokenSecret,
    p_access_expires_at: accessExpiresAt,
    p_refresh_expires_at: refreshExpiresAt,
  });
  if (finalizeError || !connectionId) {
    return callbackMessage("The secure connection record could not be finalized. Restart authorization; no success was recorded.", 500);
  }

  const result = new URL(APP_RETURN_URL);
  result.searchParams.set("commerce_connection", "shopify_success");
  result.searchParams.set("shop", shop);
  return Response.redirect(result.toString(), 303);
}
