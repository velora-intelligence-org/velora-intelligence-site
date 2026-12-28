import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
const migration=readFileSync("supabase/migrations/20261229120000_enforce_submission_case_approval_claim.sql","utf8");
const endpoint=readFileSync("supabase/functions/velora-automation-approval/index.ts","utf8");
test("submission-case jobs wait for approval and claim only with matching owner stamps",()=>{
 assert.match(migration,/j\.approved_by is not null/);
 assert.match(migration,/approver\.user_id=j\.approved_by/);
 assert.match(migration,/lower\(coalesce\(approver\.role,''\)\) in \('owner','admin'\)/);
 assert.match(migration,/j\.approved_at is not null/);
 assert.match(migration,/j\.created_by=v_user/);
 assert.match(migration,/'submission_allowed',false/);
 assert.match(migration,/for update of j,c skip locked/);
 assert.match(migration,/'waiting_human'/);
 assert.match(migration,/approval_case_snapshot_hash/);
 assert.match(migration,/sha256\(convert_to/);
 assert.match(migration,/exactly one case/);
 assert.match(migration,/task_family is distinct from 'submission_execution'/);
 assert.match(migration,/from public,anon,service_role/);
});
test("approval RPC derives actor from auth.uid and excludes service-role callers",()=>{
 assert.match(migration,/v_actor uuid:=auth\.uid\(\)/);
 assert.doesNotMatch(migration,/p_approver_id/);
 assert.match(migration,/from public,anon,service_role/);
 assert.match(migration,/to authenticated/);
 assert.match(migration,/automation_job_events/);
 assert.match(migration,/guard_automation_job_approval_stamp/);
 assert.match(migration,/current_setting\('velora\.approval_rpc',true\)/);
 assert.match(migration,/coalesce\(auth\.role\(\),''\)/);
});
test("Edge endpoint calls approval RPC with caller JWT and no service-role key",()=>{
 assert.match(endpoint,/userClient\.rpc\(\s*["']velora_decide_automation_job_approval["']/);
 assert.doesNotMatch(endpoint,/SUPABASE_SERVICE_ROLE_KEY|SUPABASE_SECRET_KEY/);
 assert.doesNotMatch(endpoint,/from\(["']automation_jobs["']\)\.update/);
 assert.doesNotMatch(endpoint,/from\(["']automation_job_events["']\)\.insert/);
});
