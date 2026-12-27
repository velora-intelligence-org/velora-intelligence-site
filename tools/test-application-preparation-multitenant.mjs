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
assert.match(migration, /FOR UPDATE OF j SKIP LOCKED/);
assert.doesNotMatch(migration, /fe577b61-ce5a-4a47-9663-32cf9a19b2d7|b07f388c-71a4-42d4-9656-71167f21a8fc/);

assert.doesNotMatch(worker, /ORG_ID|OWNER_ID|fe577b61-ce5a-4a47-9663-32cf9a19b2d7|b07f388c-71a4-42d4-9656-71167f21a8fc/);
assert.match(worker, /job\.organization_id/);
assert.match(worker, /app\.created_by/);
assert.match(worker, /organization_members/);
assert.match(worker, /auto_prepare_enabled/);
assert.match(worker, /OWNER_DISABLED_PREPARATION/);
assert.match(worker, /NEEDS APPLICANT'S INPUT/);

assert.match(sqlTest, /disabled, stale, unverified or non-member application/i);
assert.match(sqlTest, /Preparation should pause when no applicant has opted in/);
assert.match(sqlTest, /exactly one opted-in, member-owned, fresh-open job/);

console.log("Multi-tenant application preparation queue contracts passed.");
