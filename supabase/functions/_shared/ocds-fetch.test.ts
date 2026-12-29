import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { fetchOcdsJson, type FetchLike } from "./ocds-fetch.ts";

Deno.test("retries 429 using bounded Retry-After seconds", async () => {
  const delays: number[] = [];
  let calls = 0;
  const fetcher: FetchLike = async () => {
    calls++;
    return calls === 1
      ? new Response("rate limited", { status: 429, headers: { "Retry-After": "2" } })
      : new Response(JSON.stringify({ releases: [] }), { status: 200 });
  };
  const result = await fetchOcdsJson("https://example.test/ocds", fetcher, async (ms) => { delays.push(ms); });
  assertEquals(calls, 2);
  assertEquals(delays, [2000]);
  assertEquals(result.releases, []);
});

Deno.test("retries transient 5xx with bounded exponential delay", async () => {
  const delays: number[] = [];
  let calls = 0;
  const fetcher: FetchLike = async () => {
    calls++;
    return calls < 3
      ? new Response("temporary failure", { status: 503 })
      : new Response(JSON.stringify({ releases: [{ id: "r1" }] }), { status: 200 });
  };
  const result = await fetchOcdsJson("https://example.test/ocds", fetcher, async (ms) => { delays.push(ms); });
  assertEquals(calls, 3);
  assertEquals(delays, [1000, 2000]);
  assertEquals((result.releases as unknown[]).length, 1);
});

Deno.test("does not retry 401/403 and rejects after the retry budget", async () => {
  let forbiddenCalls = 0;
  await assertRejects(() => fetchOcdsJson("https://example.test/ocds", async () => {
    forbiddenCalls++;
    return new Response("forbidden", { status: 403 });
  }, async () => {}), Error, "UPSTREAM_HTTP_ERROR_403");
  assertEquals(forbiddenCalls, 1);

  let unavailableCalls = 0;
  await assertRejects(() => fetchOcdsJson("https://example.test/ocds", async () => {
    unavailableCalls++;
    return new Response("unavailable", { status: 503 });
  }, async () => {}), Error, "UPSTREAM_HTTP_ERROR_503");
  assertEquals(unavailableCalls, 3);
});

Deno.test("caps Retry-After and rejects invalid JSON", async () => {
  const delays: number[] = [];
  let calls = 0;
  await assertRejects(() => fetchOcdsJson("https://example.test/ocds", async () => {
    calls++;
    return new Response("busy", { status: 429, headers: { "Retry-After": "9999" } });
  }, async (ms) => { delays.push(ms); }), Error, "UPSTREAM_HTTP_ERROR_429");
  assertEquals(calls, 3);
  assertEquals(delays, [30_000, 30_000]);

  await assertRejects(() => fetchOcdsJson("https://example.test/ocds", async () =>
    new Response("not-json", { status: 200 }), async () => {}), Error, "UPSTREAM_INVALID_JSON");
});
