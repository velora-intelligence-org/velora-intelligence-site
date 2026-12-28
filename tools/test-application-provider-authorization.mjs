import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const migration = readFileSync("supabase/migrations/20261227234000_enforce_application_provider_authorization.sql", "utf8");
const sqlTest = readFileSync("tools/test-application-provider-authorization.sql", "utf8");
const edge = readFileSync("supabase/functions/velora-automation-approval/index.ts", "utf8");
const preparer = readFileSync("supabase/functions/velora-application-preparer/index.ts", "utf8");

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
assert.ok(migration.includes("jsonb_each(to_jsonb(NEW))") && migration.includes("key = ANY(v_attestation_columns)") && migration.includes("n.value IS DISTINCT FROM o.value"), "attestor cannot mutate non-attestation application columns");
assert.match(sqlTest, /unrelated_custom_role_denied/, "an unrelated custom role must be rejected by the real migration trigger");
assert.match(sqlTest, /issuer_cannot_mutate_application_content/, "the issuer must not mutate applicant content");
assert.ok(migration.includes("GRANT UPDATE (\n  submission_route_verified,adapter_verified,verified_submission_url,\n  portal_provider,adapter_verification_evidence\n) ON public.job_applications TO velora_provider_attestor;"), "test issuer is granted only attestation-column updates");
assert.ok(migration.includes("CREATE POLICY job_applications_provider_attestor_update"), "attestor has a dedicated RLS update policy for job applications");
assert.ok(migration.includes("CREATE POLICY velora_submission_cases_provider_attestor_update"), "attestor has a dedicated RLS update policy for submission cases");
assert.ok(migration.includes("ALTER ROLE velora_provider_attestor NOLOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOBYPASSRLS"), "attestor role is hardened without RLS bypass or role/database creation");
assert.ok(migration.includes("ALTER ROLE velora_provider_attestor_login NOLOGIN NOSUPERUSER NOCREATEROLE NOCREATEDB NOBYPASSRLS"), "verifier login remains disabled until out-of-band provisioning");
assert.ok(migration.includes("GRANT velora_provider_attestor TO velora_provider_attestor_login WITH INHERIT FALSE"), "verifier login must explicitly assume attestor privileges");
assert.match(sqlTest, /service_role_cannot_insert_attestation/, "test generic service_role INSERT cannot mint provider evidence");
assert.match(sqlTest, /service_role_cannot_self_attest/, "test generic service_role UPDATE cannot mint provider evidence");
assert.match(migration, /guard_job_application_provider_attestations/);
assert.match(migration, /guard_submission_case_provider_attestations/);
assert.match(migration, /Only the dedicated provider-attestor role may change provider attestations/);
assert.match(migration, /adapter_verification_evidence='\{\}'::jsonb/);

assert.match(migration, /GRANT EXECUTE ON FUNCTION public\.velora_decide_automation_job_approval[\s\S]*TO service_role/);
assert.match(edge, /admin\.rpc\("velora_decide_automation_job_approval"/);
assert.match(edge, /authData\.user\.id/);
assert.match(edge, /Workspace owner or administrator permission required/);
assert.doesNotMatch(edge, /admin\.from\("automation_jobs"\)\s*\.update/);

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
