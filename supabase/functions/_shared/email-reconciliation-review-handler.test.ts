import { createEmailReconciliationReviewHandler } from "./email-reconciliation-review-handler.ts";

const OWNER = "11111111-1111-4111-8111-111111111111";
const OTHER = "22222222-2222-4222-8222-222222222222";
const ACTION_ID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const ORG_ID = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
const CREATED = "2026-12-24T10:00:00.000Z";
const UPDATED = "2026-12-24T10:02:00.000Z";
const action = {
  id: ACTION_ID, organization_id: ORG_ID, action_type: "email", status: "send_uncertain",
  recipient: "billing@example.com", subject: "Invoice follow-up", created_at: CREATED, updated_at: UPDATED
};

function queryResult(table: string, state: any, db: any) {
  const filters: Record<string, unknown> = {};
  const chain: any = {
    select() { return chain; },
    eq(key: string, value: unknown) { filters[key] = value; return chain; },
    maybeSingle() {
      state.reads.push({ table, filters: { ...filters } });
      if (table === "velora_action_requests") return Promise.resolve({ data: state.action, error: state.actionError || null });
      if (table === "organizations") return Promise.resolve({ data: state.organization, error: state.organizationError || null });
      if (table === "velora_gmail_connections") return Promise.resolve({ data: state.connection, error: state.connectionError || null });
      return Promise.resolve({ data: null, error: null });
    }
  };
  return chain;
}

async function encryptedConnection() {
  const rawKey = crypto.getRandomValues(new Uint8Array(32));
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const key = await crypto.subtle.importKey("raw", rawKey, { name: "AES-GCM" }, false, ["encrypt"]);
  const cipher = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, key, new TextEncoder().encode("mock-refresh-token"));
  const b64 = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes));
  return {
    rawKey: b64(rawKey),
    connection: {
      id: "connection-1", user_id: OWNER, email: "odorhenry56@gmail.com",
      scopes: ["https://www.googleapis.com/auth/gmail.readonly"], connection_status: "connected",
      refresh_token_ciphertext: b64(new Uint8Array(cipher)), refresh_token_iv: b64(iv)
    }
  };
}

function setup(options: any = {}) {
  const state = {
    action: options.action === undefined ? { ...action } : options.action,
    organization: options.organization === undefined ? { id: ORG_ID, owner_id: OWNER } : options.organization,
    connection: options.connection === undefined ? null : options.connection,
    actionError: null, organizationError: null, connectionError: null,
    reads: [] as any[], writes: [] as any[]
  };
  const deps = {
    env: (key: string) => ({
      SUPABASE_URL: "https://supabase.test", SUPABASE_ANON_KEY: "anon", SUPABASE_SERVICE_ROLE_KEY: "service",
      GOOGLE_CLIENT_ID: "client", GOOGLE_CLIENT_SECRET: "secret",
      GMAIL_TOKEN_ENCRYPTION_KEY: options.encryptionKey || ""
    } as Record<string, string>)[key] || "",
    createUserClient: (_url: string, _key: string, bearer: string) => ({
      auth: { getUser: async (token: string) => {
        state.reads.push({ authToken: token, bearer });
        return options.authError ? { data: { user: null }, error: new Error("bad token") } :
          { data: { user: { id: options.userId || OWNER } }, error: null };
      } }
    }),
    createServiceClient: () => ({ from: (table: string) => queryResult(table, state, null) }),
    fetch: options.fetch || (async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.includes("oauth2.googleapis.com/token")) return Response.json({ access_token: "mock-access-token" });
      if (url.includes("/messages?q=")) return Response.json({ messages: [] });
      if (url.includes("/messages/")) return Response.json({
        id: "sent-1", threadId: "thread-1", internalDate: String(Date.parse(UPDATED)),
        payload: { headers: [{ name: "To", value: "billing@example.com" }, { name: "Subject", value: "Invoice follow-up" }] }
      });
      throw new Error("Unexpected mocked fetch URL: " + url);
    })
  };
  return { state, handler: createEmailReconciliationReviewHandler(deps as any) };
}

function request(body: unknown = { action_id: ACTION_ID }, headers: Record<string, string> = {}) {
  return new Request("https://edge.test/review", {
    method: "POST", headers: { Authorization: "Bearer test-user-token", "Content-Type": "application/json", ...headers },
    body: JSON.stringify(body)
  });
}

Deno.test("preflight is 204 with no body; non-POST and disallowed origins are rejected", async () => {
  const { handler } = setup();
  const preflight = await handler(new Request("https://edge.test/review", { method: "OPTIONS" }));
  if (preflight.status !== 204 || (await preflight.text()) !== "") throw new Error("OPTIONS must be an empty 204");
  const get = await handler(new Request("https://edge.test/review", { method: "GET" }));
  if (get.status !== 405) throw new Error("GET must be rejected");
  const blocked = await handler(request(undefined, { Origin: "https://attacker.test" }));
  if (blocked.status !== 403) throw new Error("untrusted origin must be rejected");
});

Deno.test("missing and invalid bearer sessions are rejected before service-role reads", async () => {
  const missing = setup();
  const noAuth = await missing.handler(new Request("https://edge.test/review", { method: "POST", body: "{}" }));
  if (noAuth.status !== 401) throw new Error("missing bearer must be rejected");
  const invalid = setup({ authError: true });
  const bad = await invalid.handler(request());
  if (bad.status !== 401 || invalid.state.reads.some((r) => r.table)) throw new Error("invalid JWT must stop before DB reads");
});

Deno.test("invalid JSON and malformed action IDs are rejected", async () => {
  const { handler } = setup();
  const malformed = new Request("https://edge.test/review", { method: "POST", headers: { Authorization: "Bearer token" }, body: "{" });
  if ((await handler(malformed)).status !== 400) throw new Error("invalid JSON must be rejected");
  if ((await handler(request({ action_id: "not-a-uuid" }))).status !== 400) throw new Error("invalid ID must be rejected");
});

Deno.test("non-owner is denied before action status is disclosed or Gmail is contacted", async () => {
  let fetched = false;
  const { handler } = setup({ userId: OTHER, fetch: async () => { fetched = true; return Response.json({}); } });
  const response = await handler(request());
  if (response.status !== 403 || fetched) throw new Error("non-owner must be denied before Gmail access");
});

Deno.test("non-email and non-uncertain actions are rejected", async () => {
  for (const patch of [{ action_type: "application" }, { status: "executed" }]) {
    const { handler } = setup({ action: { ...action, ...patch } });
    if ((await handler(request())).status !== 409) throw new Error("ineligible action was accepted");
  }
});

Deno.test("missing connection, missing read-only scope, and invalid encryption key fail closed", async () => {
  const missing = setup();
  const missingResponse = await missing.handler(request());
  if (missingResponse.status !== 503) throw new Error("missing Gmail connection must fail closed");
  const encrypted = await encryptedConnection();
  const noScope = setup({ connection: { ...encrypted.connection, scopes: [] }, encryptionKey: encrypted.rawKey });
  if ((await noScope.handler(request())).status !== 503) throw new Error("missing read-only scope must fail closed");
  const badKey = setup({ connection: encrypted.connection, encryptionKey: "bad-key" });
  if ((await badKey.handler(request())).status !== 503) throw new Error("invalid key must fail closed");
});

Deno.test("OAuth refresh failure never returns secrets", async () => {
  const encrypted = await encryptedConnection();
  const { handler } = setup({
    connection: encrypted.connection, encryptionKey: encrypted.rawKey,
    fetch: async () => Response.json({ error: "invalid_grant", refresh_token: "must-not-leak" }, { status: 400 })
  });
  const response = await handler(request());
  const text = await response.text();
  if (response.status !== 503 || text.includes("must-not-leak") || text.includes("mock-refresh-token"))
    throw new Error("OAuth failure must not expose tokens");
});

Deno.test("Gmail search failure and unreadable message metadata return errors without writes", async () => {
  const encrypted = await encryptedConnection();
  const searchFailure = setup({
    connection: encrypted.connection, encryptionKey: encrypted.rawKey,
    fetch: async (input: RequestInfo | URL) => String(input).includes("oauth2")
      ? Response.json({ access_token: "token" }) : Response.json({ error: "denied" }, { status: 403 })
  });
  if ((await searchFailure.handler(request())).status !== 502) throw new Error("Gmail search failure must surface as 502");
  const metadataFailure = setup({
    connection: encrypted.connection, encryptionKey: encrypted.rawKey,
    fetch: async (input: RequestInfo | URL) => String(input).includes("oauth2")
      ? Response.json({ access_token: "token" })
      : String(input).includes("/messages?q=") ? Response.json({ messages: [{ id: "sent-1" }] })
      : Response.json({ error: "metadata denied" }, { status: 403 })
  });
  if ((await metadataFailure.handler(request())).status !== 502) throw new Error("metadata failure must not become no-match");
});

Deno.test("no match, unique match, ambiguous match, and nextPageToken have explicit review-only outcomes", async () => {
  const encrypted = await encryptedConnection();
  const makeFetch = (messages: any[], nextPageToken?: string) => async (input: RequestInfo | URL) => {
    const url = String(input);
    if (url.includes("oauth2")) return Response.json({ access_token: "token" });
    if (url.includes("/messages?q=")) return Response.json({ messages: messages.map((m) => ({ id: m.id })), nextPageToken });
    const id = decodeURIComponent(url.split("/messages/")[1].split("?")[0]);
    return Response.json(messages.find((m) => m.id === id));
  };
  const base = { id: "sent-1", threadId: "thread-1", internalDate: String(Date.parse(UPDATED)),
    payload: { headers: [{ name: "To", value: "billing@example.com" }, { name: "Subject", value: "Invoice follow-up" }] } };
  for (const [messages, next, expected] of [
    [[], undefined, "no_match"],
    [[base], undefined, "review_candidate"],
    [[base, { ...base, id: "sent-2" }], undefined, "ambiguous"],
    [[base], "next-page", "search_incomplete"]
  ] as any[]) {
    const { handler } = setup({ connection: encrypted.connection, encryptionKey: encrypted.rawKey, fetch: makeFetch(messages, next) });
    const response = await handler(request());
    const data = await response.json();
    if (response.status !== 200 || data.outcome !== expected || data.action_status_unchanged !== true)
      throw new Error("unexpected review-only outcome; expected=" + expected + "; status=" + response.status + "; data=" + JSON.stringify(data));
  }
});

Deno.test("review endpoint never invokes database mutation methods or Gmail send endpoints", async () => {
  const encrypted = await encryptedConnection();
  const { handler, state } = setup({
    connection: encrypted.connection, encryptionKey: encrypted.rawKey,
    fetch: async (input: RequestInfo | URL) => {
      const url = String(input);
      if (url.includes("oauth2")) return Response.json({ access_token: "token" });
      if (url.includes("/messages?q=")) return Response.json({ messages: [] });
      if (url.includes("/messages/send")) throw new Error("send endpoint must never be called");
      return Response.json({});
    }
  });
  const response = await handler(request());
  if (response.status !== 200 || state.writes.length !== 0) throw new Error("review must remain read-only");
  if (state.reads.filter((r) => r.table).length !== 3) throw new Error("expected only action, owner, and connection reads");
});
