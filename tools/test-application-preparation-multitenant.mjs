import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync("supabase/migrations/20261227235500_multitenant_application_preparation_queue.sql", "utf8");
const worker = readFileSync("supabase/functions/velora-scheduled-application-preparer/index.ts", "utf8");
const sqlTest = readFileSync("tools/test-application-preparation-multitenant.sql", "utf8");

assert.match(migration, /ap\.auto_prepare_enabled IS TRUE/);
assert.match(migration, /om\.organization_id = ja\.organization_id/);
assert.match(migration, /om\.user_id = ja\.created_by/);
assert.match(migration, /so\.source_verified IS TRUE/);
assert.match(migration, /so\.current_status_verification = 'verified_open'/);
assert.match(migration, /so\.current_status_checked_at >= now\(\) - interval '7 days'/);
assert.equal((migration.match(/so\.current_status_checked_at <= now\(\)/g) || []).length, 3, "all preparation SQL paths must reject future-dated source checks");
assert.match(worker, /checkedAt <= Date\.now\(\)/, "scheduled preparation must reject future-dated source checks");
assert.match(migration, /FOR UPDATE OF j SKIP LOCKED/);
assert.doesNotMatch(migration, /fe577b61-ce5a-4a47-9663-32cf9a19b2d7|b07f388c-71a4-42d4-9656-71167f21a8fc/);

assert.doesNotMatch(worker, /ORG_ID|OWNER_ID|fe577b61-ce5a-4a47-9663-32cf9a19b2d7|b07f388c-71a4-42d4-9656-71167f21a8fc/);
assert.match(worker, /job\.organization_id/);
assert.match(worker, /app\.created_by/);
assert.match(worker, /organization_members/);
assert.match(worker, /auto_prepare_enabled/);
assert.match(worker, /OWNER_DISABLED_PREPARATION/);
const queueDeferrals = worker.match(/status: "queued",\s*available_at: "2099-12-31T23:59:59\.000Z"/g) || [];
assert.equal(queueDeferrals.length, 2, "both owner opt-out and source-verification deferrals must return claimed jobs to queued");

assert.match(worker, /NEEDS APPLICANT'S INPUT/);
const noJobsIndex = worker.indexOf("if (claimed.length === 0)");
const providerCheckIndex = worker.indexOf("if (!groqKey && !geminiKey)");
assert.ok(noJobsIndex >= 0 && providerCheckIndex > noJobsIndex, "empty queues must not fail because provider keys are absent");


assert.match(sqlTest, /disabled, stale, unverified or non-member application/i);
assert.match(sqlTest, /Preparation should pause when no applicant has opted in/);
assert.match(sqlTest, /exactly one opted-in, member-owned, fresh-open job/);

console.log("Multi-tenant application preparation queue contracts passed.");
