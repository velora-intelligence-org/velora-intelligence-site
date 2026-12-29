import { handleRequest } from "../supabase/functions/velora-referral-revenue-engine/index.ts";

const allowedOrigins = [
  "https://odorhenry002.github.io",
  "https://velora-intelligence-org.github.io",
  "https://velora-intelligence-site.vercel.app",
];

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
