import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { verifyOneGrantsGovSourceRecord } from "./grantsgov-readonly-api-adapter.ts";

const stored = { id: "12345", title: "Research & Development Award" };
const opportunityNumber = "ABC-2026-01";
const fixedNow = () => new Date("2026-12-26T01:00:00.000Z");

function detail(id = 12345, title = stored.title) {
  return { errorcode: 0, data: { id, opportunityNumber, opportunityTitle: title, revision: "9" } };
}
function search(status = "posted", hitCount = 1, id = 12345, number = opportunityNumber, title = stored.title) {
  return { errorcode: 0, data: { hitCount, oppHits: [{ id, number, title, oppStatus: status }] } };
}
function response(value: unknown, status = 200): Response {
  return new Response(JSON.stringify(value), { status, headers: { "content-type": "application/json" } });
}

Deno.test("uses stored numeric ID for detail first, then exact opportunity number for Search2", async () => {
  const calls: { url: string; body: any; init: RequestInit }[] = [];
  const result = await verifyOneGrantsGovSourceRecord(stored, {
    now: fixedNow,
    fetcher: async (input, init = {}) => {
      calls.push({ url: String(input), body: JSON.parse(String(init.body)), init });
      return response(calls.length === 1 ? detail() : search());
    },
  });
  assertEquals(result.ok, true);
  if (!result.ok) return;
  assertEquals(result.result.verification, "verified_open");
  assertEquals(calls.length, 2);
  assertEquals(calls[0].url, "https://api.grants.gov/v1/api/fetchOpportunity");
  assertEquals(calls[0].body, { opportunityId: 12345 });
  assertEquals(calls[1].url, "https://api.grants.gov/v1/api/search2");
  assertEquals(calls[1].body, {
    rows: "10", keyword: "", oppNum: opportunityNumber, eligibilities: "", agencies: "",
    oppStatuses: "posted|forecasted|closed|archived", aln: "", fundingCategories: "",
  });
  assertEquals(calls.every(x => x.init.method === "POST" && x.init.redirect === "error"), true);
});

Deno.test("detail identity mismatch fails before Search2", async () => {
  for (const fixture of [detail(99999), detail(12345, "Different title")]) {
    let calls = 0;
    const result = await verifyOneGrantsGovSourceRecord(stored, {
      now: fixedNow,
      fetcher: async () => response(calls++ === 0 ? fixture : search()),
    });
    assertEquals(result.ok, false);
    assertEquals(calls, 1);
  }
});

Deno.test("Search2 duplicate or inconsistent hit count remains unverified", async () => {
  const result = await verifyOneGrantsGovSourceRecord(stored, {
    now: fixedNow,
    fetcher: async (_input, init) => {
      const body = JSON.parse(String(init?.body));
      return response(body.opportunityId ? detail() : search("posted", 2));
    },
  });
  assertEquals(result.ok, true);
  if (result.ok) assertEquals(result.result.verification, "unverified");
});

Deno.test("forecasted, closed and archived are verified not open", async () => {
  for (const status of ["forecasted", "closed", "archived"]) {
    let calls = 0;
    const result = await verifyOneGrantsGovSourceRecord(stored, {
      now: fixedNow,
      fetcher: async () => response(calls++ === 0 ? detail() : search(status)),
    });
    assertEquals(result.ok, true);
    if (result.ok) assertEquals(result.result.verification, "verified_not_open");
  }
});

Deno.test("posted with elapsed or malformed close date remains unverified", async () => {
  for (const closeDate of ["12/25/2026", "02/31/2027"]) {
    let calls = 0;
    const result = await verifyOneGrantsGovSourceRecord(stored, {
      now: fixedNow,
      fetcher: async () => response(calls++ === 0 ? detail() : {
        errorcode: 0,
        data: { hitCount: 1, oppHits: [{ id: 12345, number: opportunityNumber, title: stored.title, oppStatus: "posted", closeDate }] },
      }),
    });
    assertEquals(result.ok, true);
    if (result.ok) assertEquals(result.result.verification, "unverified");
  }
});

Deno.test("HTTP errors, malformed JSON and oversized responses fail closed", async () => {
  const http = await verifyOneGrantsGovSourceRecord(stored, { now: fixedNow, fetcher: async () => response({}, 429) });
  assertEquals(http.ok, false);
  const malformed = await verifyOneGrantsGovSourceRecord(stored, { now: fixedNow, fetcher: async () => new Response("{bad") });
  assertEquals(malformed.ok, false);
  const oversized = await verifyOneGrantsGovSourceRecord(stored, {
    now: fixedNow,
    fetcher: async () => new Response("x".repeat(1024 * 1024 + 1)),
  });
  assertEquals(oversized.ok, false);
});

Deno.test("invalid stored numeric IDs do not invoke the publisher", async () => {
  let calls = 0;
  const result = await verifyOneGrantsGovSourceRecord({ id: "not-numeric", title: stored.title }, {
    now: fixedNow,
    fetcher: async () => { calls++; return response({}); },
  });
  assertEquals(result.ok, false);
  assertEquals(calls, 0);
});


Deno.test("uses only the official Grants.gov staging origin when explicitly requested", async () => {
  const calls: string[] = [];
  const result = await verifyOneGrantsGovSourceRecord(stored, {
    now: fixedNow,
    baseUrl: "https://api.staging.grants.gov",
    fetcher: async (input, init = {}) => {
      calls.push(String(input));
      return response(calls.length === 1 ? detail() : search());
    },
  });
  assertEquals(result.ok, true);
  assertEquals(calls, [
    "https://api.staging.grants.gov/v1/api/fetchOpportunity",
    "https://api.staging.grants.gov/v1/api/search2",
  ]);
});

Deno.test("rejects non-official API origins before making a request", async () => {
  let calls = 0;
  const result = await verifyOneGrantsGovSourceRecord(stored, {
    now: fixedNow,
    baseUrl: "https://attacker.example",
    fetcher: async () => { calls++; return response({}); },
  });
  assertEquals(result.ok, false);
  assertEquals(calls, 0);
});
