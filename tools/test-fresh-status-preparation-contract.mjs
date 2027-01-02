import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(path, "utf8");
const manual = read("supabase/functions/velora-application-preparer/index.ts");
const scheduled = read("supabase/functions/velora-scheduled-application-preparer/index.ts");
const providerClient = read("supabase/functions/velora-scheduled-application-preparer/provider-client.ts");
const migration = read("supabase/migrations/20270101021000_require_fresh_verified_open_status_for_preparation.sql");

test("manual preparation blocks stale or future source status before CV download and provider calls", () => {
  const gate = manual.indexOf("const listingIsCurrentAndOpen");
  const download = manual.indexOf(".from(\"velora-private-applications\").download");
  const groq = manual.indexOf("api.groq.com/openai/v1/chat/completions");
  const gemini = manual.indexOf("generativelanguage.googleapis.com");
  assert.ok(gate >= 0 && download > gate && groq > gate && gemini > gate);
  assert.match(manual, /statusAgeMs >= 0/);
  assert.match(manual, /statusAgeMs <= 24 \* 60 \* 60 \* 1000/);
  assert.match(manual, /opportunity\.source_verified === true/);
  assert.match(manual, /opportunity\.current_status_verification === "verified_open"/);
});

test("scheduled preparation requires the same non-future 24-hour status gate before CV access", () => {
  const gate = scheduled.indexOf("const listingIsCurrentAndOpen");
  const download = scheduled.indexOf("db.storage.from(\"velora-private-applications\").download");
  const providerCall = scheduled.indexOf("generateDraft(");
  assert.ok(gate >= 0 && download > gate && providerCall > download);
  assert.ok(providerClient.includes("https://api.groq.com/openai/v1/chat/completions"));
  assert.ok(providerClient.includes("https://generativelanguage.googleapis.com"));
  assert.match(scheduled, /Date\.now\(\) - checkedAt >= 0/);
  assert.match(scheduled, /Date\.now\(\) - checkedAt <= 24 \* 60 \* 60 \* 1000/);
  assert.match(scheduled, /WAITING_FOR_SOURCE_VERIFICATION: listing is not confirmed open within the last 24 hours/);
  assert.match(scheduled, /attempts: Math\.max\(0, \(Number\(job\.attempt\) \|\| 1\) - 1\)/);
});

test("database requeue only releases source-verification holds with a fresh non-future open status", () => {
  assert.match(migration, /j\.last_error LIKE 'WAITING_FOR_SOURCE_VERIFICATION%'/);
  assert.match(migration, /so\.current_status_checked_at >= now\(\) - interval '24 hours'/);
  assert.match(migration, /so\.current_status_checked_at <= now\(\)/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.velora_requeue_verified_application_preparation_jobs\(\)[\s\S]*?FROM PUBLIC, anon, authenticated/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.velora_requeue_verified_application_preparation_jobs\(\)[\s\S]*?TO service_role/);
});

test("CanadaBuys triage releases only fresh verified-open tasks and holds future/stale timestamps", () => {
  assert.match(migration, /so\.current_status_checked_at >= now\(\) - interval '24 hours'/);
  assert.match(migration, /so\.current_status_checked_at <= now\(\)/);
  assert.match(migration, /so\.current_status_checked_at > now\(\)/);
  assert.match(migration, /WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS/);
});

test("unrelated owner-confirmation holds are not released by the source-verification requeue", () => {
  assert.match(migration, /j\.last_error LIKE 'WAITING_FOR_SOURCE_VERIFICATION%'/);
  assert.match(migration, /Only release jobs held by the source-verification gate/);
});
