import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import { generateDraft } from "./provider-client.ts";

const groqOk = () => new Response(JSON.stringify({
  choices: [{ message: { content: "A bounded draft" } }], usage: { total_tokens: 12 },
}), { status: 200, headers: { "content-type": "application/json" } });
const base = {
  groqKey: "test", groqModel: "test-model", geminiKey: "gemini-test",
  geminiModel: "gemini-model", allowGeminiFallback: true, maxOutputTokens: 500,
  maxAttempts: 1, sleep: async (_ms: number) => {},
};

Deno.test("Groq success uses redirect rejection and bounded token count", async () => {
  let request: RequestInit | undefined;
  const result = await generateDraft("p", "s", {
    ...base, fetchImpl: async (_url, init) => { request = init; return groqOk(); },
  });
  assertEquals(result.provider, "groq");
  assertEquals(request?.redirect, "error");
  assertEquals(JSON.parse(String(request?.body)).max_completion_tokens, 500);
});

for (const status of [401, 403]) {
  Deno.test(`Groq ${status} never falls back to Gemini`, async () => {
    let calls = 0;
    await assertRejects(() => generateDraft("p", "s", {
      ...base, fetchImpl: async () => { calls++; return new Response("{}", { status }); },
    }), Error, "provider_authentication_failed");
    assertEquals(calls, 1);
  });
}

Deno.test("oversized chunked body is cancelled and rejected", async () => {
  let cancelled = false;
  const body = new ReadableStream<Uint8Array>({
    pull(controller) { controller.enqueue(new Uint8Array(2048)); },
    cancel() { cancelled = true; },
  });
  await assertRejects(() => generateDraft("p", "s", {
    ...base, maxResponseBytes: 1024, fetchImpl: async () => new Response(body, { status: 200 }),
  }), Error, "provider_response_too_large");
  assertEquals(cancelled, true);
});

Deno.test("declared oversized body is rejected before parsing", async () => {
  await assertRejects(() => generateDraft("p", "s", {
    ...base, maxResponseBytes: 1024,
    fetchImpl: async () => new Response("{}", { status: 200, headers: { "content-length": "4096" } }),
  }), Error, "provider_response_too_large");
});

Deno.test("malformed JSON is terminal and does not trigger fallback", async () => {
  let calls = 0;
  await assertRejects(() => generateDraft("p", "s", {
    ...base, fetchImpl: async () => { calls++; return new Response("{", { status: 200 }); },
  }), Error, "provider_invalid_response");
  assertEquals(calls, 1);
});

Deno.test("transient primary failure can use explicitly enabled Gemini fallback", async () => {
  let calls = 0;
  const result = await generateDraft("p", "s", {
    ...base, fetchImpl: async () => {
      calls++;
      return calls === 1
        ? new Response("{}", { status: 503 })
        : new Response(JSON.stringify({
          candidates: [{ finishReason: "STOP", content: { parts: [{ text: "Fallback draft" }] } }],
          usageMetadata: { totalTokenCount: 10 },
        }), { status: 200 });
    },
  });
  assertEquals(result.provider, "google_gemini");
  assertEquals(result.fallback_used, true);
});

Deno.test("slow body stream is aborted within the configured timeout", async () => {
  await assertRejects(() => generateDraft("p", "s", {
    ...base, timeoutMs: 1000,
    fetchImpl: async (_url, init) => new Response(new ReadableStream({
      pull(_controller) {
        return new Promise((_resolve, reject) => {
          init?.signal?.addEventListener("abort", () => reject(new Error("aborted")), { once: true });
        });
      },
    }), { status: 200 }),
  }), Error, "provider_timeout");
});
