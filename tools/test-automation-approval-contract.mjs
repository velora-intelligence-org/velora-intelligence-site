import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const approval = readFileSync("supabase/functions/velora-automation-approval/index.ts", "utf8");
const migration = readFileSync("supabase/migrations/20270102010000_enforce_submission_claim_approval.sql", "utf8");
const insertGuard = readFileSync("supabase/migrations/20270102020000_guard_automation_job_approval_inserts.sql", "utf8");

test("approval endpoint delegates state and audit writes to one atomic service-role RPC", () => {
  assert.match(approval, /admin\.rpc\(["']velora_decide_automation_job_approval["']/);
  assert.match(approval, /p_approver_id:\s*authData\.user\.id/);
  assert.doesNotMatch(approval, /from\(["']automation_jobs["']\)\.update/);
  assert.doesNotMatch(approval, /from\(["']automation_job_events["']\)\.insert/);
});

test("atomic approval RPC is not callable by browser or authenticated clients", () => {
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.velora_decide_automation_job_approval\(uuid,uuid,boolean,text\)[\s\S]*?FROM PUBLIC, anon, authenticated/);
  assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.velora_decide_automation_job_approval\(uuid,uuid,boolean,text\)[\s\S]*?TO service_role/);
  assert.match(migration, /Workspace owner or administrator permission required/);
  assert.match(migration, /INSERT INTO public\.automation_job_events/);
});

test("submission claims require explicit approval stamps from a current workspace owner or admin", () => {
  assert.match(migration, /j\.requires_human_approval IS TRUE/);
  assert.match(migration, /j\.approved_by IS NOT NULL/);
  assert.match(migration, /j\.approved_at IS NOT NULL/);
  assert.match(migration, /o\.owner_id = j\.approved_by/);
  assert.match(migration, /lower\(coalesce\(approver\.role, ''\)\) IN \('owner', 'admin'\)/);
});

test("new and legacy unapproved submission tasks remain waiting-human and submission-disabled", () => {
  assert.match(migration, /SET status = 'waiting_human'[\s\S]*?requires_human_approval = true/);
  assert.match(migration, /'execution_state', 'awaiting_human_approval'/);
  assert.match(migration, /'submission_allowed', false/);
  assert.match(migration, /'approval_required', true/);
});

test("uncertain and receipt states are excluded from automatic submission-task claims", () => {
  for (const state of ["submitting", "submission_unknown", "receipt_candidate", "receipt_detected", "submitted"]) {
    assert.ok(migration.includes("'" + state + "'"), "missing protected state: " + state);
  }
});

test("API clients cannot forge approval stamps or directly insert execution task families", () => {
  assert.match(insertGuard, /current_user IN \('anon', 'authenticated', 'service_role'\)/);
  assert.match(insertGuard, /NEW\.approved_by IS NOT NULL OR NEW\.approved_at IS NOT NULL/);
  assert.match(insertGuard, /coalesce\\(NEW\\.task_family, ''\\) IN \\('application_submission', 'submission_execution'\\)/);
  assert.match(insertGuard, /BEFORE INSERT OR UPDATE ON public\.automation_jobs/);
  const pgFixture = readFileSync("tools/test-submission-approval-claim-boundary.sql", "utf8");
  assert.match(pgFixture, /Authenticated client inserted a pre-approved submission task/);
  assert.match(pgFixture, /Authenticated client directly created an application execution task/);
  assert.match(pgFixture, /Permitted internal task/);
});
