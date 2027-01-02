import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const source = read("../supabase/functions/velora-scheduled-application-preparer/index.ts");
const provider = read("../supabase/functions/velora-scheduled-application-preparer/provider-client.ts");

test("worker has an emergency pause and owner profile gate before claiming jobs", () => {
  const guard = source.indexOf("VELORA_APPLICATION_PREPARATION_PAUSED");
  const profileGate = source.indexOf('rpc("velora_application_preparation_is_enabled"');
  const claim = source.indexOf('rpc("velora_claim_application_preparation_jobs"');
  assert.ok(guard >= 0 && profileGate > guard && claim > profileGate);
  assert.match(source, /=== "true"/);
});

test("worker refuses unverified or stale listings before CV download or provider invocation", () => {
  const gate = source.indexOf("const listingIsCurrentAndOpen");
  const download = source.indexOf('db.storage.from("velora-private-applications").download');
  const providerCall = source.indexOf("generateDraft(");
  assert.ok(gate >= 0 && download > gate && providerCall > download);
  assert.match(source, /WAITING_FOR_SOURCE_VERIFICATION/);
  assert.match(source, /2099-12-31T23:59:59\\.000Z/);
  assert.match(source, /source_verified === true/);
  assert.match(source, /current_status_verification === "verified_open"/);
  assert.match(source, /Date\\.now\\(\\) - checkedAt >= 0/);
  assert.match(source, /Date\\.now\\(\\) - checkedAt <= 24 \\* 60 \\* 60 \\* 1000/);
});

test("dedicated provider client routes Groq first and Gemini only through explicit fallback", () => {
  assert.ok(provider.includes("https://api.groq.com/openai/v1/chat/completions"));
  assert.ok(provider.includes("https://generativelanguage.googleapis.com"));
  assert.match(source, /generateDraft\\(/);
  assert.match(source, /shouldUseGeminiCvFallback/);
  assert.match(provider, /if \\(!options\\.geminiKey \\|\\| !options\\.allowGeminiFallback\\)/);
});

test("provider transport is bounded and rejects unsafe responses", () => {
  assert.match(provider, /maxResponseBytes/);
  assert.match(provider, /provider_response_too_large/);
  assert.match(provider, /redirect: "error"/);
  assert.match(provider, /provider_invalid_response/);
  assert.match(provider, /provider_authentication_failed/);
  assert.match(provider, /readWithAbort/);
});

test("worker uses bounded text extraction, fixed batch cap and records provider telemetry", () => {
  assert.match(source, /extractCvText\\(blob\\)/);
  assert.match(source, /Math\\.min\\(1,/);
  assert.match(source, /fallback_used/);
  assert.match(source, /latency_ms/);
  assert.match(source, /usage/);
  assert.match(source, /cvExtract\\.text\\.slice\\(0,10000\\)/);
});

test("worker requires all nine non-empty draft sections before Ready for review", () => {
  assert.match(source, /normalizeHeading\\(value: string\\)/);
  assert.match(source, /normalize\\("NFKC"\\)/);
  assert.ok(source.includes('replace(/[‐‑‒–—―]/g, "-")'));
  assert.match(source, /requiredSections = \\[/);
  assert.match(source, /missingSections = requiredSections\\.filter/);
  assert.match(source, /Required draft sections missing or empty/);
  assert.match(source, /"Non-binding negotiation questions"/);
});

test("worker saves drafts only for review and never submits", () => {
  assert.match(source, /"Ready for review"/);
  assert.match(source, /No external forms, emails, or applications were submitted/);
  assert.match(source, /status: "ready"/);
  assert.match(source, /retry_scheduled/);
});

test("Gemini fallback is disabled unless the explicit opt-in is exactly true", () => {
  const routing = read("../supabase/functions/velora-scheduled-application-preparer/provider-routing.ts");
  assert.match(source, /VELORA_ALLOW_GEMINI_CV_FALLBACK/);
  assert.match(source, /shouldUseGeminiCvFallback/);
  assert.match(routing, /return value === "true"/);
});
