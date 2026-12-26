import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source=readFileSync(new URL("../supabase/functions/velora-scheduled-application-preparer/index.ts",import.meta.url),"utf8");
const provider=readFileSync(new URL("../supabase/functions/velora-scheduled-application-preparer/provider-client.ts",import.meta.url),"utf8");

test("worker is live by default with an explicit emergency pause before claiming jobs or calling providers",()=>{
 const guard=source.indexOf("VELORA_APPLICATION_PREPARATION_PAUSED");
 const profileGate=source.indexOf('rpc("velora_application_preparation_is_enabled"');
 const claim=source.indexOf('rpc("velora_claim_application_preparation_jobs"');
 const providerCall=source.indexOf("generateDraft(");
 assert.ok(guard>=0&&profileGate>guard&&claim>profileGate&&providerCall>profileGate);
 assert.match(source,/=== "true"/);
});
test("worker refuses unverified or stale listings before any provider call",()=>{
 const gate=source.indexOf("const listingIsCurrentAndOpen");
 const providerCall=source.indexOf("generateDraft(");
 assert.ok(gate>=0&&providerCall>gate);
 assert.match(source,/WAITING_FOR_SOURCE_VERIFICATION/);
 assert.match(source,/2099-12-31T23:59:59\.000Z/);
 assert.match(source,/source_verified === true/);
 assert.ok(source.includes('opp.source_url.startsWith("https://")') && source.includes('opp.source_url.startsWith("http://")'), "listing URL must use an absolute HTTP or HTTPS URL check");
});
test("worker routes to Groq first and Gemini only as fallback",()=>{
 assert.match(source,/generateDraft\(\s*userPrompt/);
 assert.ok(provider.indexOf("api.groq.com/openai/v1/chat/completions")>=0);
 assert.ok(provider.indexOf("generativelanguage.googleapis.com")>provider.indexOf("api.groq.com/openai/v1/chat/completions"));
 assert.match(source,/allowGeminiFallback/);
 assert.match(provider,/if \(!options\.geminiKey \|\| !options\.allowGeminiFallback\)/);
});
test("worker uses bounded text extraction, fixed batch cap and records provider telemetry",()=>{
 assert.match(source,/extractCvText\(blob\)/);
 assert.match(source,/Math\.min\(1,/);
 assert.match(source,/fallback_used/);
 assert.match(source,/latency_ms/);
 assert.match(source,/usage/);
 assert.match(source,/cvExtract\.text\.slice\(0,10000\)/);
});
test("worker normalizes headings and requires all nine non-empty draft sections before Ready for review",()=>{
 assert.match(source,/normalizeHeading\(value: string\)/);
 assert.match(source,/normalize\("NFKC"\)/);
 assert.ok(source.includes('replace(/[‐‑‒–—―]/g, "-")'), "Unicode hyphens must be normalized before checking headings");
 assert.match(source,/requiredSections = \[/);
 assert.match(source,/missingSections = requiredSections\.filter/);
 assert.match(source,/Required draft sections missing or empty/);
 assert.match(source,/"Non-binding negotiation questions"/);
});

test("worker saves drafts only for review and never submits",()=>{
 assert.match(source,/"Ready for review"/);
 assert.match(source,/No external forms, emails, or applications were submitted/);
 assert.match(source,/status: "ready"/);
 assert.match(source,/retry_scheduled/);
});

test("Gemini CV fallback is disabled unless the explicit opt-in is exactly true",()=>{
 const routing=readFileSync(new URL("../supabase/functions/velora-scheduled-application-preparer/provider-routing.ts",import.meta.url),"utf8");
 assert.match(source,/VELORA_ALLOW_GEMINI_CV_FALLBACK/);
 assert.match(source,/shouldUseGeminiCvFallback/);
 assert.match(provider,/options\.allowGeminiFallback/);
 assert.match(routing,/return value === "true"/);
});

test("saved draft with failed queue transition is terminal and never scheduled for provider retry",()=>{
 assert.match(source,/let draftSaved = false/);
 assert.match(source,/draftSaved = true/);
 assert.match(source,/const terminal = draftSaved \|\| !retryable \|\| attempt >= 3/);
 assert.match(source,/draft_saved_queue_reconciliation/);
 assert.match(source,/draft_saved_queue_reconciliation_required/);
});
