import test from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const manifest = JSON.parse(read("browser-extension/manifest.json"));
const background = read("browser-extension/background.js");
const bridge = read("browser-extension/bridge.js");
const agent = read("browser-extension/portal-agent.js");
const submitter = read("browser-extension/portal-submit.js");
const popup = read("browser-extension/popup.js");
const appEngine = read("application-engine.html");
const packageEndpoint = read("supabase/functions/velora-browser-application-package/index.ts");
const adapters = read("browser-extension/portal-adapters.js");
const queueEndpoint = read("supabase/functions/velora-browser-agent-queue/index.ts");
const consolePage = read("browser-agent-console.html");
const submissionHub = read("submission-hub.html");
const submissionQueue = read("supabase/functions/velora-submission-agent-queue/index.ts");
const queueMigration = read("supabase/migrations/20261220231500_durable_browser_execution_queue.sql");
const receiptMigration = read("supabase/migrations/20261227230000_receipt_candidate_integrity_hardening.sql");
const ownerIsolationMigration = read("supabase/migrations/20261228030000_submission_case_creator_scoped_identity.sql");

test("Application Engine requests an authenticated tailored application package", () => {
  assert.match(appEngine, /velora-browser-application-package/);
  assert.match(appEngine, /Authorization.*Bearer.*session\.access_token/);
  assert.match(packageEndpoint, /auth\.getUser\(\)/);
  assert.match(packageEndpoint, /app\.created_by !== authData\.user\.id/);
  assert.match(packageEndpoint, /app\.status !== "Ready for review"/);
  assert.match(packageEndpoint, /resolveVerifiedSubmissionTarget\(app\.submission_route_verified, app\.verified_submission_url\)/);
  assert.equal(packageEndpoint.includes("app.verified_submission_url || app.source_url"), false);
  assert.equal(packageEndpoint.includes("app.verified_submission_url||app.source_url"), false);

  assert.match(packageEndpoint, /cvBase64: toBase64\(pdf\)/);
  assert.match(packageEndpoint, /autoSubmitAllowed: false/);
});
test("extension is Manifest V3 and requests portal host access per site", () => {
  assert.equal(manifest.manifest_version, 3);
  assert.ok(manifest.optional_host_permissions.includes("https://*/*"));
  assert.ok(!manifest.host_permissions.includes("https://*/*"));
});
test("extension requires and attaches a tailored PDF resume", () => {
  assert.match(background, /cvBase64\.startsWith\("JVBERi0"\)/);
  assert.match(agent, /new File\(\[bytes\]/);
  assert.match(agent, /resumeInput\.files = transfer\.files/);
  assert.match(agent, /curriculum vitae/);
});
test("application package accepts HTTPS targets only and expires locally", () => {
  assert.match(background, /sourceUrl\.protocol !== "https:"/);
  assert.match(background, /MAX_AGE_MS = 24 \* 60 \* 60 \* 1000/);
  assert.match(background, /autoSubmitAllowed: input\.autoSubmitAllowed === true/);
  assert.match(background, /autoSubmitPermission/);
});
test("only Velora origins can export an application package", () => {
  assert.match(background, /VELORA_ORIGINS\.has\(origin\)/);
  assert.match(bridge, /event\.source !== window/);
  assert.match(bridge, /event\.origin !== location\.origin/);
});
test("only the extension popup can confirm a redirected HTTPS application host", () => {
  assert.match(background, /VELORA_SET_APPLICATION_TARGET/);
  assert.match(background, /Only the extension popup can change the application target/);
  assert.match(background, /target\.protocol !== "https:"/);
  assert.match(popup, /VELORA_SET_APPLICATION_TARGET/);
});
test("saved application data is readable only by the extension popup or the exact target host", () => {
  assert.match(background, /fromPopup/);
  assert.match(background, /senderHost === value\.targetHost/);
  assert.match(background, /Only the extension popup can clear the saved package/);
  assert.match(background, /Portal reports are accepted only from the saved application target website/);
});
test("ATS adapter registry includes Greenhouse, Lever, Workday, SuccessFactors and Ashby", () => {
  for (const provider of ["greenhouse", "lever", "workday", "successfactors", "ashby"]) {
    assert.ok(adapters.includes('key: "' + provider + '"'));
  }
  assert.match(adapters, /applyKnownFields/);
  assert.match(adapters, /visibleSafe/);
  assert.match(adapters, /data-automation-id/);
});
test("portal agent refuses a host mismatch and skips human-only fields", () => {
  assert.match(agent, /if \(!hostMatches\(pkg\)\)/);
  assert.match(agent, /blockedLabel/);
  assert.match(agent, /captcha/i);
  assert.match(agent, /one time code|one-time-code/i);
  assert.match(agent, /signature/i);
});
test("portal agent never clicks a submit button or accepts legal declarations", () => {
  assert.doesNotMatch(agent, /\.click\(\)/);
  assert.match(agent, /checkbox.*required/);
  assert.match(agent, /no submit button was clicked/i);
});
test("extension supports user-requested per-site permission", () => {
  assert.match(popup, /chrome\.permissions\.request/);
  assert.match(popup, /chrome\.scripting\.registerContentScripts/);
});
test("durable browser queue uses authenticated atomic claims and worker leases", () => {
  assert.match(queueEndpoint, /velora_claim_browser_application_tasks/);
  assert.match(queueEndpoint, /velora_heartbeat_browser_application_task/);
  assert.match(queueEndpoint, /velora_report_browser_application_task/);
  assert.match(queueMigration, /FOR UPDATE OF j SKIP LOCKED/i);
  assert.match(queueMigration, /coalesce\(j\.task_family,\s*\x27\x27\)\s*<>\s*\x27application_submission\x27/i);
  assert.match(queueMigration, /UNIQUE|idempotency_key/);
  assert.match(queueMigration, /adapter_verified boolean not null default false/);
  assert.match(queueMigration, /submission_unknown/);
  assert.match(queueMigration, /automatic_retry_blocked/);
});
test("browser execution requires a verified official HTTPS route and a prepared application", () => {
  assert.match(queueMigration, /submission_route_verified=true/);
  assert.match(queueMigration, /status='Ready for review'/);
  assert.match(queueEndpoint, /applicationPackage\.autoSubmitAllowed=false/);
  assert.match(queueEndpoint, /applicationPackage\.autoSubmitPermission=null/);
  assert.match(queueEndpoint, /applicationPackage\.routeMode="fill_and_human_review"/);
  assert.doesNotMatch(queueEndpoint, /permissionIsExplicit|adapterPassed|adapter_verification_evidence/);
  assert.match(consolePage, /Save candidate route \(not verified\)/);
  assert.doesNotMatch(consolePage, /submission_route_verified:true/);
  assert.match(consolePage, /https:/);
});
test("application package includes private user-owned supporting documents", () => {
  assert.match(packageEndpoint, /supporting_document_ids/);
  assert.match(packageEndpoint, /velora-private-applications/);
  assert.match(packageEndpoint, /supportingDocuments/);
  assert.match(background, /supportingDocuments/);
  assert.match(agent, /supporting document:/);
});
test("portal reports are relayed to the queue console for explicit outcome recording", () => {
  assert.match(background, /VELORA_AGENT_REPORT/);
  assert.match(bridge, /VELORA_AGENT_REPORT/);
  assert.match(consolePage, /VELORA_AGENT_REPORT/);
  assert.match(consolePage, /Finish form filling \(not submitted\)/);
  assert.match(consolePage, /outcome uncertain/i);
});

test("screening answers are supplied only when user-confirmed with evidence references", () => {
  assert.match(packageEndpoint, /answer_status", "user_confirmed"/);
  assert.match(packageEndpoint, /evidence_refs/);
  assert.match(packageEndpoint, /screeningAnswers/);
  assert.match(agent, /q\?\.answerStatus !== "user_confirmed"/);
  assert.match(agent, /q\.evidenceRefs\.length/);
});

test("portal agent flags receipt-page candidates without self-certifying submission", () => {
  assert.match(agent, /receiptPhrase/);
  assert.match(agent, /receiptCandidate/);
  assert.match(background, /receiptCandidate/);
  assert.match(consolePage, /latestReport\.receiptCandidate/);
  assert.match(consolePage, /Record receipt candidate \(unverified\)/);
  assert.match(consolePage, /sendReport\("receipt_candidate"/);
  assert.doesNotMatch(consolePage, /sendReport\("receipt_detected"/);
});

test("unified submission cases normalize jobs, grants, tenders, freelance and suppliers", () => {
 const migration = read("supabase/migrations/20261221005900_unified_submission_case_execution.sql");
 const endpoint = read("supabase/functions/velora-submission-agent-queue/index.ts");
 const hub = read("submission-hub.html");
 assert.match(migration, /velora_submission_cases/);
 assert.match(migration, /application_type in \('job','grant','tender','freelance','supplier'\)/);
 assert.match(migration, /velora_claim_submission_tasks/);
 assert.match(migration, /velora_report_submission_task/);
 assert.match(endpoint, /velora_sync_submission_cases/);
 assert.match(endpoint, /velora_claim_submission_tasks/);
 assert.match(endpoint, /velora_report_submission_task/);
 assert.match(endpoint, /autoSubmitAllowed:false/);
 assert.match(hub, /Grants/);
 assert.match(hub, /Tenders/);
 assert.match(hub, /Freelance/);
 assert.match(hub, /Suppliers/);
 assert.match(hub, /VELORA_EXPORT_APPLICATION_TO_EXTENSION/);
});

test("one-time submission lock is persistent per application and cannot be cleared with the package", () => {
  assert.match(background, /VELORA_LOCK_SUBMISSION_ATTEMPT/);
  assert.match(background, /veloraSubmissionAttemptLocks/);
  assert.match(background, /locked_before_click/);
  assert.match(background, /saved official application tab/);
  assert.ok(!background.includes('remove([PACKAGE_KEY, "veloraSubmissionAttemptedForApplicationId"'));
  assert.ok(popup.includes("Boolean(locks[p.applicationId])"));
});
test("extension release includes the production Vercel origin", () => {
  assert.equal(manifest.version, "0.6.2");
  assert.ok(manifest.host_permissions.includes("https://velora-intelligence-site.vercel.app/*"));
  assert.ok(manifest.host_permissions.includes("https://gecptrxvdjwdtlktmmry.supabase.co/*"));
  assert.ok(manifest.content_scripts[0].matches.includes("https://velora-intelligence-site.vercel.app/*"));
  assert.ok(bridge.includes("https://velora-intelligence-site.vercel.app"));
});

test("final portal submission is separate, one-time, user-authorized and host-bound", () => {
  assert.match(popup, /FINAL SUBMISSION/);
  assert.match(popup, /authorize one submission attempt now/);
  assert.match(submitter, /VELORA_LOCK_SUBMISSION_ATTEMPT/);
  assert.match(submitter, /saved official application host/);
  assert.match(submitter, /CAPTCHA detected/);
  assert.match(submitter, /MFA checkpoint detected/);
  assert.match(submitter, /required or invalid fields/);
  assert.match(submitter, /more than one possible submit button/i);
  assert.match(submitter, /outcome uncertain/i);
  assert.match(submitter, /portal_confirmation_detected/);
  assert.doesNotMatch(agent, /\\.click\\(\\)/);
});


test("authenticated queue worker uses alarms, short-lived session sync, heartbeats and receipt-safe outcomes", () => {
  assert.ok(manifest.permissions.includes("alarms"));
  assert.match(background, /VELORA_SET_QUEUE_SESSION/);
  assert.match(background, /velora-queue-poll/);
  assert.match(background, /queueRequest\("heartbeat"/);
  assert.match(background, /submission_unknown/);
  assert.match(bridge, /VELORA_QUEUE_SESSION/);
  assert.match(queueEndpoint, /register_worker/);
  assert.match(queueEndpoint, /isAllowedVeloraOrigin\(origin\)/);
  assert.match(queueEndpoint, /veloraCorsHeaders\(/);
  assert.match(queueEndpoint, /pause_requested/);
  assert.match(consolePage, /syncExtensionSession/);
});

test("claimed application tabs inject the page agent only after the exact official host and optional permission are confirmed", () => {
  assert.match(background, /chrome\.tabs\.onUpdated\.addListener/);
  assert.match(background, /task\.tab_id !== tabId/);
  assert.match(background, /chrome\.permissions\.contains/);
  assert.match(background, /files: \["portal-adapters\.js", "portal-agent\.js"\]/);
  assert.match(background, /waiting_for_site_permission/);
});
test("queue refuses to open an application without a verified official HTTPS submission route", () => {
  assert.match(queueEndpoint, /submission_route_verified/);
  assert.match(queueEndpoint, /verified official HTTPS submission route/);
  assert.match(queueEndpoint, /lease_released:true/);
});

test("worker receipt observations remain unverified candidates, never confirmed submissions", () => {
  assert.match(receiptMigration, /'receipt_candidate'/);
  assert.match(receiptMigration, /'receipt_detected','submitted'/);
  assert.match(receiptMigration, /receipt_verified',false/);
  assert.match(receiptMigration, /guard_job_application_execution_fields/);
  assert.match(receiptMigration, /guard_submission_case_receipt_fields/);
  assert.match(receiptMigration, /velora_confirm_submission_case_handoff/);
  assert.match(receiptMigration, /receipt_independently_verified\x27,false/);
  assert.match(receiptMigration, /a\.created_by=v_user/);
  assert.match(receiptMigration, /c\.created_by=v_user/);
  assert.match(queueEndpoint, /receipt_candidate/);
  assert.doesNotMatch(queueEndpoint, /const allowed=\[.*receipt_detected/);
  assert.match(background, /outcome = "receipt_candidate"/);
});

test("both submission consoles record portal confirmations only as unverified candidates", () => {
  for (const page of [consolePage, submissionHub]) {
    assert.ok(page.includes("Record receipt candidate (unverified)"));
    assert.ok(page.includes('sendReport("receipt_candidate"') || page.includes('report("receipt_candidate"'));
    assert.ok(!page.includes('receipt_detected"'));
    assert.ok(page.includes("receipt-phrase"));
    assert.ok(page.includes("confirmation_phrase"));
    assert.ok(page.includes("velora_confirm_submission_case_handoff") || page===consolePage);
    if(page===submissionHub){assert.ok(page.includes("Confirm I submitted this application"));assert.ok(page.includes("p_human_confirmed:true"));assert.ok(page.includes("window.confirm"));}
    if(page===submissionHub)assert.ok(page.includes("provider receipt not independently verified"));
  }
});

test("unified submission queue loads the authenticated profile before building its package", () => {
  const profileRead = submissionQueue.indexOf('from("application_profiles").select("full_name,email,phone,location")');
  const packageBuild = submissionQueue.indexOf("const pkg={");
  assert.ok(profileRead >= 0 && packageBuild > profileRead, "profile must be fetched before package construction");
  assert.ok(submissionQueue.includes("if(profileError)return reply"));
  assert.ok(submissionQueue.includes("fullName:profile?.full_name"));
  assert.ok(submissionQueue.includes("isAllowedVeloraOrigin(origin)"), "submission queue must enforce the shared exact-origin allowlist");
  assert.ok(submissionQueue.includes("veloraCorsHeaders("), "submission queue must use shared CORS headers");
});


test("submission case source identity is creator-scoped to prevent cross-member SECURITY DEFINER upserts", () => {
  assert.match(ownerIsolationMigration, /UNIQUE \(organization_id, created_by, application_type, source_table, source_record_id\)/);
  assert.match(ownerIsolationMigration, /DROP CONSTRAINT/);
  assert.match(ownerIsolationMigration, /SECURITY DEFINER syncs cannot overwrite another workspace member case/);
  assert.match(read("tools/test-receipt-candidate-integrity.sql"), /Member A private title/);
  assert.match(read("tools/test-receipt-candidate-integrity.sql"), /Member B refreshed title/);
  assert.match(read("tools/test-receipt-candidate-integrity.sql"), /member B source sync overwrote member A case/);
  assert.match(read("tools/test-receipt-candidate-integrity.sql"), /SELECT public\.velora_sync_submission_cases\(\)/);
  assert.match(read("tools/test-receipt-candidate-integrity.sql"), /real source-sync RPC did not preserve one case per creator/);
  assert.match(read("tools/test-receipt-candidate-integrity.sql"), /real member B source-sync RPC overwrote member A case/);
});

test("both browser queue endpoints enforce the shared exact-origin CORS policy", () => {
  for (const endpoint of [queueEndpoint, submissionQueue]) {
    assert.match(endpoint, /isAllowedVeloraOrigin\(origin\)/);
    assert.match(endpoint, /veloraCorsHeaders\(/);
    assert.match(endpoint, /if\(!isAllowedVeloraOrigin\(origin\)\)/);
  }
});

test("creator-scoped migration recreates every source-sync upsert against the new unique key", () => {
  const migration = read("supabase/migrations/20261228030000_submission_case_creator_scoped_identity.sql");
  const syncFunction = migration.slice(migration.indexOf("create or replace function public.velora_sync_submission_cases()"));
  const scopedConflict = "on conflict(organization_id,created_by,application_type,source_table,source_record_id)";
  const legacyConflict = "on conflict(organization_id,application_type,source_table,source_record_id)";
  assert.equal(syncFunction.toLowerCase().split(scopedConflict).length - 1, 5);
  assert.equal(syncFunction.toLowerCase().includes(legacyConflict), false);
  assert.ok(syncFunction.toLowerCase().includes("revoke all on function public.velora_sync_submission_cases() from public,anon;"));
  assert.ok(syncFunction.toLowerCase().includes("grant execute on function public.velora_sync_submission_cases() to authenticated;"));
});


test("owner-facing browser console stores only an unverified route candidate", () => {
  assert.match(consolePage, /candidate_submission_url:parsed\.href/);
  assert.match(consolePage, /Save candidate route \(not verified\)/);
  assert.doesNotMatch(consolePage, /submission_route_verified:true/);
  assert.match(consolePage, /verified_submission_url:null/);
  assert.match(consolePage, /submission_route_verified:false/);
  assert.doesNotMatch(consolePage, /verified_submission_url:parsed\.href/);
  assert.match(consolePage, /route remains blocked/i);
});
test("submission hub stores only an unverified route candidate", () => {
  assert.match(submissionHub, /candidate_submission_url:u\.href/);
  assert.match(submissionHub, /Save candidate route and prepare case/);
  assert.doesNotMatch(submissionHub, /submission_route_verified:true/);
  assert.match(submissionHub, /verified_submission_url:null/);
  assert.match(submissionHub, /submission_route_verified:false/);
  assert.doesNotMatch(submissionHub, /verified_submission_url:u\.href/);
  assert.match(submissionHub, /route remains blocked/i);
});
