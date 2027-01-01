import { handleShopifyCallback } from "./shopify-callback-handler.ts";
import { canonicalizeShopifyQuery, hmacSha256Hex } from "./shopify-oauth.ts";

const NOW = 1_800_000_000_000;
const STATE = "a".repeat(64);
const SECRET = "test-shopify-secret";
const ACCESS_TOKEN = "shpat_test_token_must_never_leak";

async function signedCallbackUrl(overrides: Record<string, string> = {}): Promise<string> {
  const params = new URLSearchParams({
    code: "one-time-authorization-code",
    shop: "velora-demo.myshopify.com",
    state: STATE,
    timestamp: String(Math.floor(NOW / 1000)),
    ...overrides,
  });
  params.set("hmac", await hmacSha256Hex(SECRET, canonicalizeShopifyQuery(params)));
  return `https://project.supabase.co/functions/v1/commerce-connection-callback?${params.toString()}`;
}

async function signedDenialUrl(): Promise<string> {
  const params = new URLSearchParams({
    error: "access_denied",
    error_description: "merchant declined",
    shop: "velora-demo.myshopify.com",
    state: STATE,
    timestamp: String(Math.floor(NOW / 1000)),
  });
  params.set("hmac", await hmacSha256Hex(SECRET, canonicalizeShopifyQuery(params)));
  return `https://project.supabase.co/functions/v1/commerce-connection-callback?${params.toString()}`;
}

function dependencies(
  calls: string[],
  fetchCalls: string[],
  options: {
    grantedScopes?: string;
    tokenResponseOk?: boolean;
    tokenData?: Record<string, unknown>;
  } = {},
) {
  const rpcArgs: Record<string, Record<string, unknown>> = {};
  const fetchMethods: string[] = [];
  const fetchBodies: string[] = [];
  const expectedScopes = ["read_products", "read_inventory"];
  return {
    rpcArgs,
    fetchMethods,
    fetchBodies,
    env: (name: string) => ({
      SUPABASE_URL: "https://project.supabase.co",
      SUPABASE_SERVICE_ROLE_KEY: "test-service-role",
      SHOPIFY_CLIENT_ID: "test-client",
      SHOPIFY_CLIENT_SECRET: SECRET,
    } as Record<string, string>)[name] || "",
    createAdmin: (_url: string, _key: string) => ({
      rpc: async (name: string, args: Record<string, unknown>) => {
        calls.push(name);
        rpcArgs[name] = args;
        if (name === "velora_consume_shopify_oauth_state") {
          return { data: [{ id: "state-id", requested_scopes: expectedScopes }], error: null };
        }
        return { data: "connection-id", error: null };
      },
    }),
    fetcher: async (input: RequestInfo | URL, init?: RequestInit) => {
      fetchCalls.push(String(input));
      fetchMethods.push(String(init?.method || "GET"));
      fetchBodies.push(String(init?.body || ""));
      return {
        ok: options.tokenResponseOk ?? true,
        status: options.tokenResponseOk === false ? 401 : 200,
        json: async () => options.tokenData ?? {
          access_token: ACCESS_TOKEN,
          scope: options.grantedScopes ?? "read_products,read_inventory",
          expires_in: 3600,
        },
        request: new Request(String(input), init),
      } as Response;
    },
    now: () => NOW,
  };
}

Deno.test("signed Shopify authorization denial consumes state and never exchanges or finalizes a token", async () => {
  const calls: string[] = [];
  const fetchCalls: string[] = [];
  const url = await signedDenialUrl();
  const response = await handleShopifyCallback(
    new Request(url, { method: "GET" }),
    dependencies(calls, fetchCalls),
  );

  if (response.status !== 403) throw new Error(`Expected 403 denial, got ${response.status}`);
  const html = await response.text();
  if (!html.includes("Shopify authorization was declined")) throw new Error("Expected neutral decline message");
  if (html.includes("merchant declined")) throw new Error("Provider error description leaked into response");
  if (calls.join(",") !== "velora_consume_shopify_oauth_state") {
    throw new Error(`Unexpected RPC sequence: ${calls.join(",")}`);
  }
  if (fetchCalls.length !== 0) throw new Error("Token exchange was attempted after denial");
});

Deno.test("invalid HMAC denial does not consume state or contact Shopify", async () => {
  const calls: string[] = [];
  const fetchCalls: string[] = [];
  const url = new URL(await signedDenialUrl());
  url.searchParams.set("hmac", "f".repeat(64));
  const response = await handleShopifyCallback(
    new Request(url.toString(), { method: "GET" }),
    dependencies(calls, fetchCalls),
  );

  if (response.status !== 401) throw new Error(`Expected 401 for invalid HMAC, got ${response.status}`);
  if (calls.length !== 0) throw new Error("Invalid HMAC reached state-consumption RPC");
  if (fetchCalls.length !== 0) throw new Error("Invalid HMAC contacted Shopify");
});

Deno.test("successful callback exchanges once, finalizes exact read-only scopes, and never exposes the token", async () => {
  const calls: string[] = [];
  const fetchCalls: string[] = [];
  const deps = dependencies(calls, fetchCalls);
  const response = await handleShopifyCallback(
    new Request(await signedCallbackUrl(), { method: "GET" }),
    deps,
  );

  if (response.status !== 303) throw new Error(`Expected 303 redirect, got ${response.status}`);
  const location = response.headers.get("location") || "";
  if (!location.includes("commerce_connection=shopify_success") ||
      !location.includes("shop=velora-demo.myshopify.com")) {
    throw new Error("Successful callback did not redirect to the expected connection result");
  }
  if (calls.join(",") !== "velora_consume_shopify_oauth_state,velora_finalize_shopify_oauth") {
    throw new Error(`Unexpected RPC order: ${calls.join(",")}`);
  }
  if (fetchCalls.length !== 1 ||
      fetchCalls[0] !== "https://velora-demo.myshopify.com/admin/oauth/access_token") {
    throw new Error(`Expected one token exchange at the verified shop endpoint, got ${fetchCalls.join(",")}`);
  }

  if (deps.fetchMethods[0] !== "POST") throw new Error("Shopify token exchange did not use POST");
  const exchangeBody = JSON.parse(deps.fetchBodies[0]);
  if (exchangeBody.client_id !== "test-client" || exchangeBody.client_secret !== SECRET ||
      exchangeBody.code !== "one-time-authorization-code") {
    throw new Error("Shopify token exchange body did not contain the expected mocked OAuth credentials/code");
  }

  const finalizeArgs = deps.rpcArgs.velora_finalize_shopify_oauth;
  if (!finalizeArgs) throw new Error("Finalization RPC was not called");
  const expectedScopes = ["read_products", "read_inventory"];
  if (JSON.stringify(finalizeArgs.p_granted_scopes) !== JSON.stringify(expectedScopes)) {
    throw new Error(`Finalizer received unexpected scopes: ${JSON.stringify(finalizeArgs.p_granted_scopes)}`);
  }
  const tokenSecret = String(finalizeArgs.p_token_secret || "");
  const parsedSecret = JSON.parse(tokenSecret);
  if (parsedSecret.access_token !== ACCESS_TOKEN) throw new Error("Finalizer did not receive the exchanged access token");
  if (parsedSecret.granted_scopes.join(",") !== "read_products,read_inventory") {
    throw new Error("Token secret did not preserve the exact read-only scope set");
  }
  if (finalizeArgs.p_state_id !== "state-id" ||
      finalizeArgs.p_shop_domain !== "velora-demo.myshopify.com") {
    throw new Error("Finalizer received incorrect consumed-state or shop identity");
  }

  const responseText = await response.clone().text();
  const responseMaterial = [responseText, location, ...response.headers.values()].join("\n");
  if (responseMaterial.includes(ACCESS_TOKEN) || responseMaterial.includes(tokenSecret)) {
    throw new Error("Access token or token-secret payload leaked through the callback response");
  }
  if (fetchCalls.some((value) => value.includes(ACCESS_TOKEN))) {
    throw new Error("Access token unexpectedly appeared in the token-exchange URL");
  }
});

Deno.test("callback rejects extra Shopify scopes and does not finalize", async () => {
  const calls: string[] = [];
  const fetchCalls: string[] = [];
  const deps = dependencies(calls, fetchCalls, { grantedScopes: "read_products,read_inventory,read_orders" });
  const response = await handleShopifyCallback(
    new Request(await signedCallbackUrl(), { method: "GET" }),
    deps,
  );
  if (response.status !== 403) throw new Error(`Expected 403 for extra scope, got ${response.status}`);
  if (calls.join(",") !== "velora_consume_shopify_oauth_state") {
    throw new Error(`Unexpected RPC calls for extra scope: ${calls.join(",")}`);
  }
  if (fetchCalls.length !== 1) throw new Error("Expected one mocked token exchange before scope validation");
  if (deps.rpcArgs.velora_finalize_shopify_oauth) throw new Error("Extra scopes reached token finalization");
});

Deno.test("Shopify token exchange failure never reaches finalization", async () => {
  const calls: string[] = [];
  const fetchCalls: string[] = [];
  const deps = dependencies(calls, fetchCalls, { tokenResponseOk: false });
  const response = await handleShopifyCallback(
    new Request(await signedCallbackUrl(), { method: "GET" }),
    deps,
  );
  if (response.status !== 502) throw new Error(`Expected 502 for token exchange failure, got ${response.status}`);
  if (calls.join(",") !== "velora_consume_shopify_oauth_state") {
    throw new Error(`Unexpected RPC calls after token exchange failure: ${calls.join(",")}`);
  }
  if (deps.rpcArgs.velora_finalize_shopify_oauth) throw new Error("Failed token exchange reached finalization");
});
