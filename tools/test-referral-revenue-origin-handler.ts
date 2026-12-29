import { handleRequest } from "../supabase/functions/velora-referral-revenue-engine/index.ts";

const allowedOrigins = ["https://velora-intelligence-site.vercel.app"];

Deno.test("OPTIONS and POST reflect only exact allowlisted origins", async () => {
  for (const origin of allowedOrigins) {
    const preflight = await handleRequest(new Request("https://edge.test", {
      method: "OPTIONS",
      headers: { Origin: origin },
    }));
    if (preflight.status !== 200) throw new Error(`Expected 200 OPTIONS for ${origin}, got ${preflight.status}`);
    if (preflight.headers.get("Access-Control-Allow-Origin") !== origin) {
      throw new Error(`Incorrect preflight origin reflection for ${origin}`);
    }

    const post = await handleRequest(new Request("https://edge.test", {
      method: "POST",
      headers: { Origin: origin, "Content-Type": "application/json" },
      body: JSON.stringify({ action: "dashboard" }),
    }));
    if (post.status !== 401) throw new Error(`Expected unauthenticated POST to return 401 for ${origin}, got ${post.status}`);
    if (post.headers.get("Access-Control-Allow-Origin") !== origin) {
      throw new Error(`Incorrect POST origin reflection for ${origin}`);
    }
  }
});

Deno.test("missing, untrusted and spoofed origins are rejected for OPTIONS and POST", async () => {
  const rejectedOrigins: Array<string | null> = [
    null,
    "https://odorhenry002.github.io",
    "https://velora-intelligence-org.github.io",
    "https://evil.example",
    "https://velora-intelligence-site.vercel.app.evil.example",
    "https://sub.velora-intelligence-site.vercel.app",
    "https://velora-intelligence-site.vercel.app:443.evil.example",
  ];
  for (const origin of rejectedOrigins) {
    for (const method of ["OPTIONS", "POST"]) {
      const headers = new Headers();
      if (origin !== null) headers.set("Origin", origin);
      if (method === "POST") headers.set("Content-Type", "application/json");
      const response = await handleRequest(new Request("https://edge.test", {
        method,
        headers,
        ...(method === "POST" ? { body: JSON.stringify({ action: "dashboard" }) } : {}),
      }));
      if (response.status !== 403) throw new Error(`Expected 403 for ${method} origin ${origin}, got ${response.status}`);
      if (response.headers.has("Access-Control-Allow-Origin")) {
        throw new Error(`Rejected origin received Access-Control-Allow-Origin: ${origin}`);
      }
    }
  }
});


let mockedSupabaseQueue: Promise<void> = Promise.resolve();

async function withMockedSupabase(userId: string, workspaceOwner: string, run: () => Promise<void>) {
  // The test runner may execute cases concurrently. Serialize process-global fetch/env overrides.
  let release!: () => void;
  const previousQueue = mockedSupabaseQueue;
  mockedSupabaseQueue = new Promise<void>((resolve) => { release = resolve; });
  await previousQueue;
  const originalFetch = globalThis.fetch;
  const envKeys = ["SUPABASE_URL", "SUPABASE_ANON_KEY", "SUPABASE_SERVICE_ROLE_KEY"] as const;
  const previous = envKeys.map((key) => Deno.env.get(key));
  Deno.env.set("SUPABASE_URL", "https://velora-test.supabase.co");
  Deno.env.set("SUPABASE_ANON_KEY", "test-anon-key");
  Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", "test-service-role-key");
  globalThis.fetch = async (input: RequestInfo | URL) => {
    // Supabase JS may pass a Request instance rather than a URL string.
    const url = input instanceof Request ? input.url : String(input);
    if (url.includes("/auth/v1/user")) {
      return Response.json({ id: userId, aud: "authenticated", role: "authenticated" });
    }
    if (url.includes("/rest/v1/organizations")) {
      return Response.json({ id: "fe577b61-ce5a-4a47-9663-32cf9a19b2d7", owner_id: workspaceOwner });
    }
    if (url.includes("/rest/v1/global_revenue_ledger")) {
      throw new Error("Dashboard must not query the untrusted revenue ledger for receipts");
    }
    if (url.includes("/rest/v1/global_sales_prospects") || url.includes("/rest/v1/commercial_deals")) {
      return Response.json([]);
    }
    throw new Error("Unexpected mocked Supabase request: " + url);
  };
  try {
    await run();
  } finally {
    globalThis.fetch = originalFetch;
    envKeys.forEach((key, index) => {
      const value = previous[index];
      if (value === undefined) Deno.env.delete(key);
      else Deno.env.set(key, value);
    });
    release();
  }
}

Deno.test("valid CORS origin does not authorize a signed-in non-owner", async () => {
  await withMockedSupabase("00000000-0000-4000-8000-000000000001", "b07f388c-71a4-42d4-9656-71167f21a8fc", async () => {
    const response = await handleRequest(new Request("https://edge.test", {
      method: "POST",
      headers: { Origin: allowedOrigins[0], Authorization: "Bearer test-user-token", "Content-Type": "application/json" },
      body: JSON.stringify({ action: "dashboard" }),
    }));
    if (response.status !== 403) throw new Error(`Expected non-owner 403, got ${response.status}`);
  });
});

Deno.test("configured owner is rejected when organization owner differs", async () => {
  await withMockedSupabase("b07f388c-71a4-42d4-9656-71167f21a8fc", "00000000-0000-4000-8000-000000000001", async () => {
    const response = await handleRequest(new Request("https://edge.test", {
      method: "POST",
      headers: { Origin: allowedOrigins[0], Authorization: "Bearer test-owner-token", "Content-Type": "application/json" },
      body: JSON.stringify({ action: "dashboard" }),
    }));
    if (response.status !== 403) throw new Error(`Expected workspace-owner mismatch 403, got ${response.status}`);
  });
});

Deno.test("owner with matching workspace passes both authorization checks", async () => {
  await withMockedSupabase("b07f388c-71a4-42d4-9656-71167f21a8fc", "b07f388c-71a4-42d4-9656-71167f21a8fc", async () => {
    const response = await handleRequest(new Request("https://edge.test", {
      method: "POST",
      headers: { Origin: allowedOrigins[0], Authorization: "Bearer test-owner-token", "Content-Type": "application/json" },
      body: JSON.stringify({ action: "unsupported-test-action" }),
    }));
    if (response.status !== 400) throw new Error(`Expected authorized request to reach action validation (400), got ${response.status}`);
  });
});

Deno.test("owner cannot create a reported or verified receipt through referral endpoint", async () => {
  await withMockedSupabase("b07f388c-71a4-42d4-9656-71167f21a8fc", "b07f388c-71a4-42d4-9656-71167f21a8fc", async () => {
    const response = await handleRequest(new Request("https://edge.test", {
      method: "POST",
      headers: { Origin: allowedOrigins[0], Authorization: "Bearer test-owner-token", "Content-Type": "application/json" },
      body: JSON.stringify({ action: "record_revenue", entry_type: "receipt", amount: 100, currency_code: "NGN", title: "User-reported payment" }),
    }));
    if (response.status !== 409) throw new Error(`Expected receipt creation to be blocked with 409, got ${response.status}`);
    const payload = await response.json();
    if (payload.counted_as_collected !== false) throw new Error("Rejected receipt must not count as collected revenue");
  });
});

Deno.test("dashboard withholds every receipt until trusted verifier evidence exists", async () => {
  await withMockedSupabase("b07f388c-71a4-42d4-9656-71167f21a8fc", "b07f388c-71a4-42d4-9656-71167f21a8fc", async () => {
    const response = await handleRequest(new Request("https://edge.test", {
      method: "POST",
      headers: { Origin: allowedOrigins[0], Authorization: "Bearer test-owner-token", "Content-Type": "application/json" },
      body: JSON.stringify({ action: "dashboard" }),
    }));
    if (response.status !== 200) throw new Error(`Expected dashboard 200, got ${response.status}`);
    const payload = await response.json();
    if (payload.totals?.verified_receipts !== 0) throw new Error("Dashboard must not count untrusted verified-status ledger rows");
    if (!Array.isArray(payload.verified_receipts) || payload.verified_receipts.length !== 0) {
      throw new Error("Dashboard must withhold receipt rows until a trusted verifier exists");
    }
    if (payload.receipt_verification_status !== "withheld_pending_trusted_verifier") {
      throw new Error("Dashboard must disclose that receipt verification is withheld");
    }
  });
});
