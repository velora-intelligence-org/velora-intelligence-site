import { assertEquals, assertRejects, assertStringIncludes } from "jsr:@std/assert@1";
import { generateDraft } from "./provider-client.ts";
const okGroq = () => new Response(JSON.stringify({ choices: [{ message: { content: "## Tailored CV\nEvidence only" } }], usage: { total_tokens: 42 } }), { status: 200 });
Deno.test("Groq success returns provider/model/usage and bounded output tokens", async () => {
  let sent: any; let redirectMode = "";
  const result = await generateDraft("prompt", "system", { groqKey:"test", groqModel:"test-model", geminiModel:"gemini-test", allowGeminiFallback:false, maxOutputTokens:99999, fetchImpl: async (_u,i) => { sent=JSON.parse(String(i?.body)); redirectMode=String(i?.redirect); return okGroq(); } });
  assertEquals(result.provider, "groq"); assertEquals(result.usage.total_tokens, 42); assertEquals(sent.max_completion_tokens, 4200); assertEquals(redirectMode, "error");
});
Deno.test("transient Groq 429 retries once then succeeds", async () => {
  let calls=0; let delays:number[]=[];
  const result=await generateDraft("p","s",{groqKey:"test",groqModel:"m",geminiModel:"g",allowGeminiFallback:false,maxOutputTokens:100,fetchImpl:async()=>{calls++;return calls===1?new Response("{}",{status:429,headers:{"retry-after":"0"}}):okGroq();},sleep:async ms=>{delays.push(ms);}});
  assertEquals(calls,2); assertEquals(result.attempts,2); assertEquals(delays,[0]);
});
Deno.test("authentication errors are not retried and never fall back unless opted in", async () => {
  let calls=0;
  await assertRejects(()=>generateDraft("p","s",{groqKey:"bad",groqModel:"m",geminiKey:"g",geminiModel:"g",allowGeminiFallback:false,maxOutputTokens:100,fetchImpl:async()=>{calls++;return new Response("{}",{status:401});},sleep:async()=>{}}),Error,"provider_authentication_failed");
  assertEquals(calls,1);
});
Deno.test("Gemini fallback requires explicit opt-in and reports fallback", async () => {
  let urls:string[]=[];
  const result=await generateDraft("p","s",{groqKey:"bad",groqModel:"m",geminiKey:"g",geminiModel:"gemini-test",allowGeminiFallback:true,maxOutputTokens:500,fetchImpl:async url=>{urls.push(String(url));return urls.length===1?new Response("{}",{status:401}):new Response(JSON.stringify({candidates:[{finishReason:"STOP",content:{parts:[{text:"Truthful draft"}]}}],usageMetadata:{totalTokenCount:7}}),{status:200});},sleep:async()=>{}});
  assertEquals(result.provider,"google_gemini"); assertEquals(result.fallback_used,true); assertEquals(result.usage.totalTokenCount,7);
  assertStringIncludes(urls[1],"gemini-test");
});
Deno.test("provider failures return sanitized categories, not raw payloads", async () => {
  await assertRejects(()=>generateDraft("p","s",{groqKey:"bad",groqModel:"m",geminiModel:"g",allowGeminiFallback:false,maxOutputTokens:500,fetchImpl:async()=>new Response(JSON.stringify({error:{message:"private provider diagnostic"}}),{status:401}),sleep:async()=>{}}),Error,"provider_authentication_failed");
});

Deno.test("response-body read remains under timeout and reports timeout rather than empty response", async () => {
  await assertRejects(() => generateDraft("p", "s", {
    groqKey: "test", groqModel: "m", geminiModel: "g",
    allowGeminiFallback: false, maxOutputTokens: 100,
    timeoutMs: 1000, maxAttempts: 1,
    fetchImpl: async (_url, init) => {
      const response = new Response("{}", { status: 200 });
      response.json = () => new Promise((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => reject(new Error("body aborted")), { once: true });
      });
      return response;
    },
    sleep: async () => {},
  }), Error, "provider_timeout");
});
