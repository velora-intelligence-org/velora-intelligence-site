import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const source=readFileSync(new URL("../supabase/functions/velora-scheduled-application-preparer/index.ts",import.meta.url),"utf8");

test("worker is live by default with an explicit emergency pause before claiming jobs or calling providers",()=>{
 const guard=source.indexOf("VELORA_APPLICATION_PREPARATION_PAUSED");
 const profileGate=source.indexOf('rpc("velora_application_preparation_is_enabled"');
 const claim=source.indexOf('rpc("velora_claim_application_preparation_jobs"');
 const groq=source.indexOf("api.groq.com/openai/v1/chat/completions");
 assert.ok(guard>=0&&profileGate>guard&&claim>profileGate&&groq>profileGate);
 assert.match(source,/=== "true"/);
});
test("worker refuses unverified or stale listings before any provider call",()=>{
 const gate=source.indexOf('opp.current_status_verification === "verified_open"');
 const groq=source.indexOf("api.groq.com/openai/v1/chat/completions");
 assert.ok(gate>=0&&groq>gate);
 assert.match(source,/WAITING_FOR_SOURCE_VERIFICATION/);
 assert.match(source,/2099-12-31T23:59:59\.000Z/);
 assert.match(source,/source_verified === true/);
 assert.ok(source.includes('opp.source_url.startsWith("https://")') && source.includes('opp.source_url.startsWith("http://")'), "listing URL must use an absolute HTTP or HTTPS URL check");
});
test("worker routes to Groq first and Gemini only as fallback",()=>{
 const groq=source.indexOf("api.groq.com/openai/v1/chat/completions");
 const gemini=source.indexOf("generativelanguage.googleapis.com");
 assert.ok(groq>=0&&gemini>groq);
 assert.match(source,/if \(!output && geminiKey && shouldUseGeminiCvFallback\(Deno\.env\.get\("VELORA_ALLOW_GEMINI_CV_FALLBACK"\)\)\)/);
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
 assert.match(routing,/return value === "true"/);
});

test("prepared drafts continue to automated checks; human intervention is limited to genuine exceptions",()=>{
 const nextAction="Continue automated eligibility, source-freshness, official-route and provider-permission checks. Escalate only missing candidate facts, legally required declarations or signatures, contracts or spending, provider-required human steps, or genuine exceptions. This preparation worker does not submit.";
 assert.ok(source.includes(`next_action: "${nextAction}"`),"scheduled preparer next_action must route into automated checks");
 const manual=readFileSync(new URL("../supabase/functions/velora-application-preparer/index.ts",import.meta.url),"utf8");
 assert.ok(manual.includes(nextAction),"manual preparation endpoint must not reinstate routine review as a gate");
 assert.doesNotMatch(source,/Review the draft, verify the listing is still open and confirm all eligibility facts/);
 assert.doesNotMatch(manual,/Review every CV fact and employer requirement/);
 assert.doesNotMatch(source,/ORG_ID|OWNER_ID|fe577b61-ce5a-4a47-9663-32cf9a19b2d7|b07f388c-71a4-42d4-9656-71167f21a8fc|HENRY/);
 assert.match(source,/job\.organization_id/);
 assert.match(source,/app\.created_by/);
 assert.match(source,/organization_members/);
 assert.match(source,/auto_prepare_enabled/);
 assert.match(source,/OWNER_DISABLED_PREPARATION/);
 const deferredQueueTransitions=source.match(/status: "queued",\s*available_at: "2099-12-31T23:59:59\.000Z"/g)||[];
 assert.equal(deferredQueueTransitions.length,2,"source-verification and owner-opt-out deferrals must release the claim back to queued");
 const noJobsIndex=source.indexOf("if (claimed.length === 0)");
 const providerCheckIndex=source.indexOf("if (!groqKey && !geminiKey)");
 assert.ok(noJobsIndex>=0 && providerCheckIndex>noJobsIndex,"empty queues must return successfully before provider configuration is required");
 assert.match(source,/NO_AI_PROVIDER_CONFIGURED/);
 assert.match(source,/released: claimed\.length/);



});
