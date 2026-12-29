import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync("supabase/migrations/20261227234000_enforce_application_provider_authorization.sql", "utf8");
const appendOnlyMigration = readFileSync("supabase/migrations/20261228010000_append_only_provider_attestations.sql", "utf8");
const approvalExecutorMigration = readFileSync("supabase/migrations/20261229130000_secure_submission_approval_executor.sql", "utf8");
const approvalExecutorSqlTest = readFileSync("supabase/tests/submission_approval_executor_boundary_test.sql", "utf8");
const browserQueue = readFileSync("supabase/functions/velora-browser-agent-queue/index.ts", "utf8");
const submissionQueue = readFileSync("supabase/functions/velora-submission-agent-queue/index.ts", "utf8");
const packageFunction = readFileSync("supabase/functions/velora-browser-application-package/index.ts", "utf8");
const sqlTest = readFileSync("tools/test-application-provider-authorization.sql", "utf8");
const edge = readFileSync("supabase/functions/velora-automation-approval/index.ts", "utf8");
const preparer = readFileSync("supabase/functions/velora-application-preparer/index.ts", "utf8");


assert.match(appendOnlyMigration, /create table if not exists public\.velora_provider_attestations/);
assert.match(appendOnlyMigration, /create table if not exists public\.velora_provider_attestation_revocations/);
assert.match(appendOnlyMigration, /Provider attestations and revocations are append-only/);
assert.match(appendOnlyMigration, /current_user <> 'velora_provider_attestor'/);
assert.match(appendOnlyMigration, /current_user <> 'velora_provider_revoker'/);
assert.match(appendOnlyMigration, /not exists\(select 1 from public\.velora_provider_attestation_revocations/);
assert.match(appendOnlyMigration, /private\.provider_attestations_active/);
assert.match(appendOnlyMigration, /language plpgsql volatile security definer/);
assert.match(appendOnlyMigration, /limit 1 for update/);
assert.match(appendOnlyMigration, /Re-read revocation after any lock wait/);
assert.match(appendOnlyMigration, /automation_jobs_provider_attestation_claim_guard/);
const claimOverrides = appendOnlyMigration.slice(appendOnlyMigration.lastIndexOf("-- Override both claim RPCs"));
assert.match(claimOverrides, /velora_claim_browser_application_tasks[\s\S]*provider_attestations_active\('job_application'/);
assert.match(claimOverrides, /velora_claim_submission_tasks[\s\S]*provider_attestations_active\('submission_case'/);
assert.match(sqlTest, /browser claim did not require and accept the active append-only attestation set/);
assert.match(sqlTest, /submission-case claim did not require and accept active route.*adapter attestations/);
assert.match(appendOnlyMigration, /Claim blocked: missing, mismatched, expired or revoked append-only provider attestations/);
assert.match(sqlTest, /legacy mutable JSON was treated as append-only provider provenance/);
assert.match(sqlTest, /service_role inserted append-only provider evidence/);
assert.match(sqlTest, /service_role rewrote append-only provider evidence/);
assert.match(sqlTest, /service_role deleted append-only provider evidence/);
assert.match(sqlTest, /revocation UPDATE unexpectedly succeeded/);
assert.match(sqlTest, /revocation DELETE unexpectedly succeeded/);
assert.match(sqlTest, /cross-subject attestation replay was accepted/);
assert.match(sqlTest, /cross-workspace attestation replay was accepted/);
assert.match(sqlTest, /cross-owner attestation replay was accepted/);
assert.match(sqlTest, /exact-URL attestation replay was accepted/);
assert.match(sqlTest, /revoked provider permission remained active/);
assert.match(sqlTest, /claim trigger/);
assert.match(sqlTest, /submission-case claim did not pass with active route and adapter attestations/);
assert.match(sqlTest, /fresh append-only evidence did not permit the guarded claim/);
assert.match(browserQueue, /velora_check_provider_attestations/);
assert.match(browserQueue, /append-only provider attestations are not currently valid/);
assert.match(browserQueue, /applicationPackage\\.autoSubmitAllowed=false/);
assert.match(browserQueue, /applicationPackage\\.autoSubmitPermission=null/);
assert.match(browserQueue, /applicationPackage\\.routeMode="fill_and_human_review"/);
assert.doesNotMatch(browserQueue, /const permission=evidence\\.automation_permission/);
assert.match(packageFunction, /velora_check_provider_attestations/);
assert.match(packageFunction, /Private document release is blocked/);
assert.match(packageFunction, /Private document release was cancelled because provider attestations changed during package preparation/);
assert.match(browserQueue, /final_document_release_revalidation/);
assert.match(submissionQueue, /final_document_release_revalidation/);
assert.match(submissionQueue, /Submission document release was cancelled because provider attestations changed during package preparation/);
assert.match(submissionQueue, /velora_check_provider_attestations/);
assert.match(submissionQueue, /No private documents were released/);

assert.match(migration, /p\.auto_submit_enabled=true/);
assert.match(migration, /p\.require_approval_for_portal=false/);
assert.match(migration, /o\.source_verified=true/);
assert.match(migration, /o\.current_status_verification='verified_open'/);
assert.match(migration, /o\.current_status_checked_at>=now\(\)-interval '7 days'/);
assert.match(migration, /o\.current_status_checked_at<=now\(\)/);
assert.ok(migration.includes("AND (a.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now()"));
assert.ok(migration.includes("AND (c.adapter_verification_evidence->>'adapter_tested_at')::timestamptz<=now()"));
assert.ok(migration.includes("AND (a.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now()"));
assert.ok(migration.includes("AND (c.adapter_verification_evidence #>> '{automation_permission,checked_at}')::timestamptz<=now()"));
assert.match(sqlTest, /Future-dated source, adapter or provider permission evidence was accepted/);
assert.match(migration, /a\.adapter_verification_evidence->>'provider_key'/);
assert.match(migration, /automation_permission,provider_key/);
assert.match(migration, /tested_submission_url/);
assert.match(migration, /automation_permission,verified_submission_url/);
assert.match(migration, /pg_input_is_valid/);
assert.match(migration, /a\.cv_document_id IS NOT NULL/);
assert.match(migration, /a\.tailored_cv_draft IS NOT NULL/);
assert.match(migration, /requires_human_approval=false/);
assert.match(migration, /SET status='waiting_human',requires_human_approval=true,approved_by=NULL,approved_at=NULL/);
assert.match(migration, /'waiting_human',65,true/);
assert.match(migration, /j\.requires_human_approval is true and j\.approved_by is not null and j\.approved_at is not null/);
assert.match(migration, /velora_decide_automation_job_approval/);
assert.match(migration, /Only the dedicated provider-attestor role may change provider attestations/);
assert.match(migration, /'submission_route_verified'[\s\S]*?'adapter_verification_evidence'/);
assert.match(migration, /private\.guard_application_provider_attestations/);
assert.match(migration, /current_user = 'velora_provider_attestor'/, "only the dedicated provider-attestor identity may issue provider evidence");
assert.ok(migration.includes("(to_jsonb(NEW) - v_attestation_columns)") && migration.includes("(to_jsonb(OLD) - v_attestation_columns)"), "attestor cannot mutate any non-attestation column, including future columns");
assert.match(sqlTest, /unrelated_custom_role_denied/, "an unrelated custom role must be rejected by the real migration trigger");
assert.match(sqlTest, /issuer_cannot_mutate_application_content/, "the issuer must not mutate applicant content");
assert.ok(migration.includes("GRANT UPDATE (\n  submission_route_verified,adapter_verified,verified_submission_url,\n  portal_provider,adapter_verification_evidence\n) ON public.job_applications TO velora_provider_attestor;"), "test issuer is granted only attestation-column updates");
assert.ok(migration.includes("CREATE POLICY job_applications_provider_attestor_update"), "attestor has a dedicated RLS update policy for job applications");
assert.ok(migration.includes("CREATE POLICY velora_submission_cases_provider_attestor_update"), "attestor has a dedicated RLS update policy for submission cases");
assert.match(migration, /ALTER ROLE velora_provider_attestor NOLOGIN NOSUPERUSER(?: NOCREATEROLE)?(?: NOCREATEDB)? NOBYPASSRLS/, "attestor role is hardened without RLS bypass or role/database creation");
assert.ok(migration.includes("ALTER ROLE velora_provider_attestor_login NOLOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOBYPASSRLS"), "verifier login remains disabled until out-of-band provisioning");
assert.ok(migration.includes("GRANT velora_provider_attestor TO velora_provider_attestor_login WITH INHERIT FALSE"), "verifier login must explicitly assume attestor privileges");
assert.match(sqlTest, /service_role_cannot_insert_attestation/, "test generic service_role INSERT cannot mint provider evidence");
assert.match(sqlTest, /service_role_cannot_self_attest/, "test generic service_role UPDATE cannot mint provider evidence");
assert.match(migration, /guard_job_application_provider_attestations/);
assert.match(migration, /guard_submission_case_provider_attestations/);
assert.match(migration, /Only the dedicated provider-attestor role may change provider attestations/);
assert.match(migration, /adapter_verification_evidence='\{\}'::jsonb/);

assert.match(approvalExecutorMigration, /ALTER FUNCTION public\.velora_decide_automation_job_approval\(uuid,boolean,text\)\s+OWNER TO velora_submission_approval_executor/);
assert.match(approvalExecutorMigration, /current_user <> 'velora_submission_approval_executor'/);
assert.match(approvalExecutorMigration, /REVOKE ALL ON FUNCTION public\.velora_decide_automation_job_approval\(uuid,uuid,boolean,text\)[\s\S]*FROM PUBLIC,anon,authenticated,service_role/);
assert.match(approvalExecutorMigration, /guard_submission_case_approval_snapshot_claim/);
assert.match(approvalExecutorMigration, /approval_case_snapshot_hash/);
assert.match(edge, /userClient\.rpc\("velora_decide_automation_job_approval"/);
assert.doesNotMatch(edge, /SUPABASE_SERVICE_ROLE_KEY|SUPABASE_SECRET_KEY|p_approver_id|admin\.rpc/);
assert.match(edge, /Workspace owner or administrator permission required/);
assert.match(approvalExecutorSqlTest, /caller-settable GUC authorized direct approval/);
assert.match(approvalExecutorSqlTest, /service-role caller forged approval stamps/);
assert.match(approvalExecutorSqlTest, /claim accepted after case content changed/);

// Authenticated preparation must not mutate the server-controlled route
// classification; verified email actions retain their evidence and approval gate.
assert.doesNotMatch(preparer, /\.update\(\{\s*application_route\s*:/);
assert.match(preparer, /const idempotencyKey = "job-application-email-v1:" \+ id/);
assert.match(preparer, /supabase\.from\("velora_action_requests"\)\.upsert/);
assert.match(preparer, /requires_human_approval: true/);
assert.match(preparer, /official_email_route_verified: true/);
assert.ok(preparer.indexOf('supabase.from("velora_action_requests").upsert') > preparer.indexOf("const officialEmailRouteVerified ="), "email action must remain behind the official-route evidence gate");


const browserClaim = migration.split("create or replace function public.velora_claim_browser_application_tasks")[1]?.split("$function$;")[0] || "";
const submissionClaim = migration.split("create or replace function public.velora_claim_submission_tasks")[1]?.split("$function$;")[0] || "";
for (const [name, body] of [["browser", browserClaim], ["submission", submissionClaim]]) {
  assert.match(body, /adapter_tested_at[\s\S]*?<=now\(\)/, name + " claim must reject future adapter attestations");
  assert.match(body, /automation_permission,checked_at[\s\S]*?<=now\(\)/, name + " claim must reject future provider-permission attestations");
}

console.log("Application provider authorization and atomic owner-approval contracts passed.");
