import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL("../" + path, import.meta.url), "utf8");
const checks = [];

function check(name, fn) {
  fn();
  checks.push(name);
}

const deploy = read(".github/workflows/deploy-pages.yml");
const legacy = read(".github/workflows/static.yml");
const oauthStart = read("supabase/functions/velora-google-oauth-start/index.ts");
const oauthCallback = read("supabase/functions/velora-google-oauth-callback/index.ts");
const gmailPkceMigration = read("supabase/migrations/20261222130000_gmail_oauth_pkce.sql");
const emailSender = read("supabase/functions/velora-email-auto-sender/index.ts");
const outboundEmailSafety = read("supabase/functions/_shared/outbound-email-safety.ts");
const emailReplyMonitor = read("supabase/functions/velora-email-reply-monitor/index.ts");
const gmailDisconnect = read("supabase/functions/velora-google-oauth-disconnect/index.ts");
const paystackHealth = read("supabase/functions/velora-paystack-health-check/index.ts");
const platformRegistry = read("platform-connections.html");
const developerAccess = read("developer-access-centre.html");
const providerAccessMigration = read("supabase/migrations/20261222120000_velora_provider_access_requests.sql");
const supabaseConfig = read("supabase/config.toml");
const paystackInit = read("supabase/functions/paystack-initialize/index.ts");
const paystackVerify = read("supabase/functions/paystack-verify/index.ts");
const rlsMigration = read("supabase/migrations/20261218180000_restrict_workspace_rpc_and_split_owner_policies.sql");
const metadataMigration = read("backend/supabase/global-opportunity-metadata.sql");
const collectionPolicy = read("docs/GLOBAL_OPPORTUNITY_COLLECTION_POLICY.md");
const actionCentre = read("action-control-centre.html");
const actionDispatcher = read("supabase/functions/velora-action-dispatcher/index.ts");
const actionApprovalAuditMigration = read("supabase/migrations/20261226180000_harden_action_approval_and_audit.sql");
const trustedOutreachMigration = read("supabase/migrations/20261226190000_trusted_business_outreach_enqueue.sql");
const trustedOutreachWorker = read("supabase/functions/velora-business-outreach-enqueue/index.ts");
const commercialLifecycle = read("supabase/migrations/20261218210000_commercial_application_contract_lifecycle.sql");
const submissionEvidence = read("supabase/migrations/20261220160000_evidence_backed_portal_submission_confirmation.sql");
const submissionHandoffGuard = read("supabase/migrations/20261220170000_require_completed_handoff_for_submitted.sql");
const globalOperations = read("global-operations-health.html");
const preparationMetricsMigration = read("supabase/migrations/20261223142000_velora_preparation_metrics_rpc.sql");
const worldBankSearchFunction = read("supabase/functions/worldbank-discovery/index.ts");
const tedSearchFunction = read("supabase/functions/market-discovery/index.ts");
const globalSweep = read("global-opportunity-sweep.html");
const proposalStudio = read("proposal-quotation-studio.html");
const globalSalesProspecting = read("global-sales-prospecting.html");
const commercialSalesPipeline = read("commercial-sales-pipeline.html");
const commercialProposalsMigration = read("supabase/migrations/20261223143500_create_commercial_proposals.sql");
const securityCleanupMigration = read("supabase/migrations/20261223150000_security_policy_index_cleanup.sql");
const proposalRlsOptimizationMigration = read("supabase/migrations/20261223152000_optimize_commercial_proposals_rls.sql");
const applicationCommand = read("application-command-centre.html");
const workerSource = read("supabase/functions/velora-task-worker/index.ts");
const scheduledPreparer = read("supabase/functions/velora-scheduled-application-preparer/index.ts");
const preparationGateMigration = read("supabase/migrations/20261224124000_application_preparation_enablement_rpc.sql");
const workerLeaseMigration = read("supabase/migrations/20261220180000_worker_heartbeat_and_retry_jitter.sql");
const workerRollback = read("docs/rollback/20261220180000_worker_heartbeat_and_retry_jitter.sql");
const replyMonitor = read("supabase/functions/velora-email-reply-monitor/index.ts");
const discoveryReliability = read("global-opportunity-discovery-source-reliability-engine.html");
const opportunitySourceVerifier = read("supabase/functions/velora-opportunity-source-verifier/index.ts");
const sourceRegistryHealthCheck = read("supabase/functions/velora-source-registry-health-check/index.ts");
const pinnedTransport = read("supabase/functions/_shared/pinned-https-transport.ts");
const destinationPolicy = read("supabase/functions/_shared/global-source-destination-policy.ts");
const southAfricaEtenders = read("supabase/functions/velora-south-africa-etenders-discovery/index.ts");

check("source fetch endpoints use DNS-pinned HTTPS and reject private destinations", () => {
  assert.match(opportunitySourceVerifier, /fetchPinnedHttps/);
  assert.doesNotMatch(opportunitySourceVerifier, /await fetch\(url\.toString/);
  assert.match(sourceRegistryHealthCheck, /fetchPinnedHttps/);
  assert.doesNotMatch(sourceRegistryHealthCheck, /await fetch\(url\.toString/);
  assert.match(pinnedTransport, /Deno\.resolveDns/);
  assert.match(pinnedTransport, /Deno\.connect/);
  assert.match(pinnedTransport, /alpnProtocols:\s*\["http\/1\.1"\]/);
  assert.match(destinationPolicy, /192\.168\.0\.0\/16/);
  assert.match(destinationPolicy, /169\.254\.0\.0\/16/);
  assert.match(destinationPolicy, /fc00::\/7/);
});

check("South Africa eTenders uses bounded DNS-pinned HTTPS for publisher pages", () => {
  assert.ok(southAfricaEtenders.includes("fetchPinnedHttps"));
  assert.ok(southAfricaEtenders.includes('fetchPinnedHttps(url, "application/json", {}, AbortSignal.timeout(30000))'));
  assert.ok(!southAfricaEtenders.includes("await fetch(url,"));
  assert.match(southAfricaEtenders, /if \(!Array\.isArray\(payload\.releases\)\)/);
  assert.match(southAfricaEtenders, /pagination exceeded the configured/);
  assert.match(southAfricaEtenders, /\.eq\("id", runId\)\.eq\("status", "running"\)\.select\("id"\)\.maybeSingle\(\)/);
  assert.match(southAfricaEtenders, /if \(finalizeError \|\| !finalizedRun\)/);
  assert.match(southAfricaEtenders, /failure_accounting_error/);
});

check("manual browser discovery activity cannot promote source health", () => {
  const start = discoveryReliability.indexOf("async function logRun(");
  const end = discoveryReliability.indexOf("async function runOne(", start);
  assert.ok(start >= 0 && end > start, "manual discovery logger must remain identifiable");
  const logger = discoveryReliability.slice(start, end);
  assert.match(logger, /global_discovery_run_history.*insert/);
  assert.doesNotMatch(logger, /global_discovery_sources.*update/);
  assert.match(discoveryReliability, /origin is not yet recorded separately/);
  assert.match(discoveryReliability, /not verified importer-health evidence/);
});

check("one automatic Pages deployment workflow", () => {
  assert.match(deploy, /push:\s*\n\s*branches:\s*\[main\]/);
  assert.match(deploy, /cancel-in-progress:\s*false/);
  assert.match(legacy, /workflow_dispatch:/);
  assert.doesNotMatch(legacy, /push:\s*\n\s*branches:/);
});

check("Gmail OAuth start authenticates and enforces workspace ownership", () => {
  assert.match(oauthStart, /auth\.getUser\(\)/);
  assert.match(oauthStart, /organization\.owner_id !== userData\.user\.id/);
  assert.match(oauthStart, /SUPABASE_SECRET_KEYS/);
  assert.match(oauthStart, /SUPABASE_PUBLISHABLE_KEYS/);
  assert.match(oauthStart, /expected_email:\s*"odorhenry56@gmail\.com"/);
  assert.match(oauthStart, /code_challenge_method:\s*"S256"/);
  assert.match(oauthStart, /const codeVerifier = b64url\(/);
  assert.match(oauthStart, /const codeChallenge = b64url\(/);
  assert.match(oauthStart, /code_verifier:\s*codeVerifier/);
});

check("Gmail OAuth callback consumes state once and encrypts refresh tokens", () => {
  assert.match(oauthCallback, /\.eq\("id", pending\.id\)[\s\S]*?\.is\("consumed_at", null\)[\s\S]*?\.select\("id"\)/);
  assert.match(oauthCallback, /AES-GCM/);
  assert.match(oauthCallback, /GMAIL_TOKEN_ENCRYPTION_KEY/);
  assert.match(oauthCallback, /gmail\.send/);
  assert.match(oauthCallback, /gmail\.readonly/);
  assert.match(oauthCallback, /odorhenry56@gmail\.com/);
  assert.match(oauthCallback, /code_verifier:\s*String\(pending\.code_verifier\)/);
  assert.match(gmailPkceMigration, /add column if not exists code_verifier/i);
});

check("Gmail OAuth supports the Vercel production origin and returns to the production Action Centre", () => {
  assert.match(oauthStart, /https:\/\/velora-intelligence-site\.vercel\.app/);
  assert.match(oauthCallback, /VELORA_ACTION_CENTRE_URL/);
  assert.match(oauthCallback, /https:\/\/velora-intelligence-site\.vercel\.app\/action-control-centre\.html/);
  assert.match(supabaseConfig, /\[functions\.velora-google-oauth-start\]\s+verify_jwt = true/);
  assert.match(supabaseConfig, /\[functions\.velora-google-oauth-callback\]\s+verify_jwt = false/);
});

check("Gmail refresh-token rotation is encrypted and owner-controlled revocation deletes local credentials only after Google confirms", () => {
  for (const source of [emailSender, emailReplyMonitor]) {
    assert.match(source, /data\.refresh_token/);
    assert.match(source, /refresh_token_ciphertext/);
    assert.match(source, /rotated refresh token could not be securely stored/);
  }
  assert.match(gmailDisconnect, /auth\.getUser/);
  assert.match(gmailDisconnect, /org\.owner_id !== userData\.user\.id/);
  assert.match(gmailDisconnect, /oauth2\.googleapis\.com\/revoke/);
  assert.match(gmailDisconnect, /local_credentials_deleted/);
  assert.match(supabaseConfig, /\[functions\.velora-google-oauth-disconnect\]\s+verify_jwt = true/);
  assert.match(supabaseConfig, /\[functions\.velora-email-reply-monitor\]\s+verify_jwt = false/);
  assert.match(actionCentre, /disconnect-gmail/);
  assert.match(actionCentre, /velora-google-oauth-disconnect/);
});

check("automatic email sender enforces per-message approval and the Account Centre exposes a searchable provider registry", () => {
  assert.match(emailSender, /approval_required_for_external_messages/);
  assert.match(emailSender, /Automatic external email is disabled or requires per-message approval/);
  assert.match(platformRegistry, /id="platform-search"/);
  assert.match(platformRegistry, /id="platform-category"/);
  assert.match(platformRegistry, /apiStatus/);
  assert.match(platformRegistry, /google_gmail/);
  assert.match(supabaseConfig, /\[functions\.velora-email-auto-sender\]\s+verify_jwt = false/);
});

check("provider developer access requests are owner-controlled, receipt-backed and never store raw credentials", () => {
  assert.match(providerAccessMigration, /enable row level security/i);
  assert.match(providerAccessMigration, /owner_approval_required/);
  assert.match(providerAccessMigration, /provider_reference/);
  assert.match(providerAccessMigration, /credential_secret_ref/);
  assert.match(providerAccessMigration, /revoke all on public\.velora_provider_access_requests from anon/i);
  assert.match(developerAccess, /approved_to_submit/);
  assert.match(developerAccess, /provider receipt\/reference is required/i);
  assert.match(developerAccess, /has not been sent/i);
  assert.match(platformRegistry, /developer-access-centre\.html/);
});

check("Paystack connection test is owner-authenticated and read-only", () => {
  assert.match(paystackHealth, /auth\.getUser/);
  assert.match(paystackHealth, /org\.owner_id\s*!==\s*userData\.user\.id/);
  assert.match(paystackHealth, /api\.paystack\.co\/transaction\/totals/);
  assert.match(paystackHealth, /method:\s*"GET"/);
  assert.match(paystackHealth, /write_operation_performed:\s*false/);
  assert.match(paystackHealth, /velora_platform_connection_events/);
  assert.match(paystackHealth, /event_type:\s*"connection_tested"/);
  assert.doesNotMatch(paystackHealth, /transaction\/initialize/);
  assert.match(platformRegistry, /Test Paystack API \(no charge\)/);
  assert.match(supabaseConfig, /\[functions\.velora-paystack-health-check\]\s+verify_jwt = true/);
});

const legacyOpportunityVerifier = read("supabase/functions/velora-opportunity-source-verifier/index.ts");
check("legacy Opportunity Desk verifier allows only exact production and legacy origins", () => {
  assert.ok(legacyOpportunityVerifier.includes('"https://velora-intelligence-site.vercel.app"'));
  assert.ok(legacyOpportunityVerifier.includes('"https://odorhenry002.github.io"'));
  assert.ok(legacyOpportunityVerifier.includes("ALLOWED_ORIGINS.has(req.headers.get"));
  assert.ok(legacyOpportunityVerifier.includes("corsHeaders(req)"));
  assert.ok(!legacyOpportunityVerifier.includes('"Access-Control-Allow-Origin": "*"'));
});

check("Paystack initialization and verification allow the deployed origins", () => {
  for (const source of [paystackInit, paystackVerify]) {
    assert.match(source, /allowedOrigins = new Set/);
    assert.match(source, /https:\/\/velora-intelligence-site\.vercel\.app/);
    assert.match(source, /https:\/\/velora-intelligence-site\.netlify\.app/);
    assert.match(source, /corsHeadersFor\(req\)/);
    assert.match(source, /Origin not allowed/);
  }
  assert.match(paystackInit, /requestOrigin === "https:\/\/odorhenry002\.github\.io" \? "\/velora-intelligence-site" : ""/);
  assert.match(paystackInit, /callback_url:\s*origin\s*\+\s*"\/payment-return\.html"/);
});

check("Paystack verification checks user, reference, live domain, amount and currency", () => {
  assert.match(paystackVerify, /\.eq\("user_id", user\.id\)/);
  assert.match(paystackVerify, /tx\?\.status === "success"/);
  assert.match(paystackVerify, /tx\?\.domain === "live"/);
  assert.match(paystackVerify, /tx\?\.reference === order\.paystack_reference/);
  assert.match(paystackVerify, /Number\(tx\.amount\) === Number\(order\.amount_kobo\)/);
  assert.match(paystackVerify, /tx\?\.currency === order\.currency_code/);
});

check("workspace RPC and owner RLS migrations remain least-privilege", () => {
  assert.match(rlsMigration, /security invoker/i);
  assert.match(rlsMigration, /revoke all on function public\.create_organization\(text\) from public, anon/i);
  assert.match(rlsMigration, /workspace owner inserts communication policy/);
  assert.match(rlsMigration, /workspace owner updates portal connectors/);
  assert.match(rlsMigration, /workspace members and owner read portal connectors/);
});

check("opportunity metadata and evidence policy stay complete", () => {
  for (const column of ["original_source_name", "submission_route", "eligibility_requirements", "qualification_requirements", "published_value", "partnership_commission_route", "current_status_verification", "work_arrangement"]) {
    assert.ok(metadataMigration.includes(column), "Missing metadata column: " + column);
  }
  assert.match(collectionPolicy, /current status/i);
  assert.match(collectionPolicy, /eligibility/i);
  assert.match(collectionPolicy, /original source/i);
  assert.match(collectionPolicy, /freelance/i);
});

check("action dispatch requires a durable workspace-owner approval record", () => {
  assert.match(actionDispatcher, /auto_send_category===\"job_application\"/);
  assert.match(actionDispatcher, /action\.application_id\|\|action\.payload\?\.auto_send_category===\"job_application\"/);
  assert.match(actionDispatcher, /Application email dispatch is disabled until source status/);
  assert.doesNotMatch(actionCentre, /source_current_verified|eligibility_verified|official_email_route_verified/);
  assert.doesNotMatch(actionCentre, /application_route:'Official email'/);
  assert.match(actionDispatcher, /action\.approved_by!==org\.owner_id\|\|!action\.approved_at/);
  assert.match(actionDispatcher, /db\.rpc\("velora_verify_action_approval"/);
  assert.match(actionApprovalAuditMigration, /new\.status := 'pending_approval'/);
  assert.match(actionApprovalAuditMigration, /'send_uncertain','held'/);
  const decisionStart = actionCentre.indexOf('async function setDecision');
  const decisionEnd = actionCentre.indexOf("$('save-policy')", decisionStart);
  const decisionHandler = actionCentre.slice(decisionStart, decisionEnd);
  assert.ok(decisionStart >= 0 && decisionEnd > decisionStart);
  assert.doesNotMatch(decisionHandler, /result\s*:/);
  assert.match(actionApprovalAuditMigration, /revoke all on table public\.velora_action_audit from public, anon, authenticated/i);
  assert.match(actionApprovalAuditMigration, /Approved action content and digest are immutable/);
  assert.match(actionApprovalAuditMigration, /approval_digest/);
  assert.match(actionApprovalAuditMigration, /velora_verify_action_approval/);
  assert.match(actionApprovalAuditMigration, /velora_claim_approved_email_action/);
  assert.match(actionApprovalAuditMigration, /Trusted workers cannot mutate approved action content/);
  assert.ok(outboundEmailSafety.includes('db.rpc("velora_claim_approved_email_action"'));
  assert.match(actionApprovalAuditMigration, /velora_finalize_action_email_send/);
  assert.ok(actionApprovalAuditMigration.includes("grant execute on function public.velora_finalize_action_email_send") && actionApprovalAuditMigration.includes("to service_role"));
  assert.ok(actionDispatcher.includes('db.rpc("velora_finalize_action_email_send"'));
  assert.doesNotMatch(actionDispatcher, /event_type:"email_sent"/);
  assert.match(actionApprovalAuditMigration, /velora_auto_email_authorizations/);
  assert.match(actionApprovalAuditMigration, /velora_authorize_auto_email_action/);
  assert.match(actionApprovalAuditMigration, /pg_advisory_xact_lock/);
  assert.match(actionApprovalAuditMigration, /email_auto_sent/);
  assert.match(emailSender, /new Set\(\["business_outreach"\]\)/);
  assert.match(emailSender, /db\.rpc\("velora_claim_auto_email_action"/);
  assert.match(emailSender, /db\.rpc\("velora_finalize_auto_email_send"/);
  assert.doesNotMatch(emailSender, /category==="job_application"/);
  assert.doesNotMatch(emailSender, /event_type:"email_provider_accepted"/);
});

check("trusted business outreach producer is owner-gated, idempotent, bounded and queue-only", () => {
  assert.match(trustedOutreachMigration, /create or replace function public\.enforce_sales_prospect_approval/);
  assert.match(trustedOutreachMigration, /Only the workspace owner may verify or approve contact-critical prospect fields/);
  assert.match(trustedOutreachMigration, /create or replace function public\.velora_enqueue_trusted_business_outreach\(/);
  assert.match(trustedOutreachMigration, /create or replace function public\.velora_enqueue_trusted_business_outreach_batch\(/);
  assert.match(trustedOutreachMigration, /velora_auto_email_enqueue_one_initial_per_prospect/);
  assert.match(trustedOutreachMigration, /prospect_verified', true/);
  assert.match(trustedOutreachMigration, /prospect_email/);
  assert.match(trustedOutreachMigration, /velora_authorize_auto_email_action/);
  assert.match(trustedOutreachMigration, /velora_email_suppressions/);
  assert.match(trustedOutreachMigration, /create table if not exists public\.velora_email_delivery_review/);
  assert.match(trustedOutreachMigration, /velora_record_email_suppression/);
  assert.match(trustedOutreachMigration, /grant select on public\.global_sales_prospects to service_role/);
  assert.match(trustedOutreachMigration, /Message content requires human review/);
  assert.match(trustedOutreachWorker, /VELORA_OUTREACH_ENQUEUE_SECRET/);
  assert.match(trustedOutreachWorker, /x-velora-outreach-enqueue-secret/);
  assert.match(trustedOutreachWorker, /velora_enqueue_trusted_business_outreach_batch/);
  assert.doesNotMatch(trustedOutreachWorker, /gmail\.googleapis\.com\/gmail\/v1\/users\/me\/messages\/send/);
  assert.match(supabaseConfig, /\[functions\.velora-business-outreach-enqueue\]\s+verify_jwt = false/);
});

check("Action Centre starts the deployed Gmail OAuth function", () => {
  assert.match(actionCentre, /functions\/v1\/velora-google-oauth-start/);
  assert.match(actionCentre, /gmail_oauth/);
});


check("consultant firm procurement is not misclassified as freelance", () => {
  const worker = read("supabase/functions/velora-task-worker/index.ts");
  assert.match(worker, /function consultantProcurementClassification/);
  assert.match(worker, /try \{\s*\/\/ Keep the deterministic classification[\s\S]*?const consultantClassification = job\.job_type === "opportunity_screen"/);
  assert.ok(worker.includes(String.raw`consultant\s+qualification\s+selection`));
  assert.ok(worker.includes(String.raw`quality\s+and\s+cost[- ]based\s+selection`));
  assert.match(worker, /Consulting firm \/ company professional-services procurement opportunity/);
  assert.match(worker, /Do not infer individual status from the generic words consultant/);
});

check("company applications require approval and submission evidence; contracts require signed and payment evidence", () => {
  assert.match(commercialLifecycle, /create table if not exists public\.commercial_applications/);
  assert.match(commercialLifecycle, /create table if not exists public\.commercial_contracts/);
  assert.match(commercialLifecycle, /status not in \('approved_to_submit'/);
  assert.match(commercialLifecycle, /submission_receipt_url is not null or submission_reference is not null/);
  assert.match(commercialLifecycle, /signed_document_url is not null and owner_approved_by is not null/);
  assert.match(commercialLifecycle, /amount_received = 0 or \(payment_evidence_url is not null and received_at is not null\)/);
  assert.match(commercialLifecycle, /enable row level security/);
  assert.match(commercialLifecycle, /revoke all on public\.commercial_applications, public\.commercial_contracts from anon/);
});


check("portal submission confirmation requires human attestation and evidence", () => {
  assert.match(submissionEvidence, /security invoker/i);
  assert.match(submissionEvidence, /auth\.uid\(\)/);
  assert.match(submissionEvidence, /and initiated_by = v_user_id/);
  assert.match(submissionEvidence, /requires a submission reference or evidence URL/i);
  assert.match(submissionEvidence, /before insert or update of status, submitted_at, submission_reference, submission_evidence_url/i);
  assert.match(submissionHandoffGuard, /h\.state = 'completed'/);
  assert.match(submissionHandoffGuard, /h\.evidence->>'confirmed_by' = auth\.uid\(\)::text/);
  assert.match(applicationCommand, /I personally submitted — record evidence/);
  assert.match(applicationCommand, /velora_confirm_portal_submission/);
});


check("uncertain Gmail reconciliation remains human-review only", () => {
  const start = replyMonitor.indexOf("for (const action of uncertainActions || [])");
  const end = replyMonitor.indexOf("const summary =", start);
  assert.ok(start >= 0 && end > start, "uncertain-action reconciliation block must exist");
  const block = replyMonitor.slice(start, end);
  assert.match(block, /reconciliation\.review_candidates\+\+/);
  assert.doesNotMatch(block, /\.update\s*\(|\.insert\s*\(|\.upsert\s*\(|\.rpc\s*\(/);
  assert.doesNotMatch(block, /status:\s*["\']executed["\']/);
  assert.doesNotMatch(block, /provider_acceptance_reconciled:\s*true/);
});
check("uncertain email reconciliation has no synthetic audit actor", () => {
  assert.doesNotMatch(replyMonitor, /const OWNER_ID\s*=/);
  const start = replyMonitor.indexOf("for (const action of uncertainActions || [])");
  const end = replyMonitor.indexOf("const summary =", start);
  assert.ok(start >= 0 && end > start);
  assert.doesNotMatch(replyMonitor.slice(start, end), /velora_action_audit|actor_id/);
});

check("automation worker heartbeats and jittered retries preserve existing queue ownership", () => {
  assert.match(workerSource, /velora_worker_heartbeat_jobs/);
  assert.match(workerSource, /setInterval/);
  assert.match(workerSource, /clearInterval/);
  assert.match(workerSource, /velora_worker_claim_jobs/);
  assert.match(workerLeaseMigration, /p_lease_seconds|locked_at/);
  assert.match(workerLeaseMigration, /random\(\)/);
  assert.match(workerLeaseMigration, /locked_by = p_worker_id/);
  assert.match(workerLeaseMigration, /grant execute .*service_role/i);
  assert.match(workerRollback, /drop function if exists public\.velora_worker_heartbeat_jobs/);
});


check("opportunity source controls remain visible to bounded quality review", () => {
  assert.match(workerSource, /output = sourceControls \+ "\\n\\n" \+ cleanedLines/);
  assert.match(workerSource, /leading Source and review controls block is authoritative/);
});


const sectorVerifier = read("supabase/functions/velora-sector-opportunity-source-verifier/index.ts");
const sectorStatusEvidence = read("supabase/functions/_shared/sector-current-status-evidence.ts");
check("aggregate feed roots are deferred from per-listing source title verification", () => {
  for (const url of [
    "https://kadppa-backend-972168318932.us-central1.run.app/api/v1/exports/oc4ids",
    "https://procurement.tarabastate.gov.ng/api/ocds/packages/2026",
    "https://projects.worldbank.org/en/projects-operations/opportunities",
    "https://www.worldbank.org/en/projects-operations/procurement"
  ]) assert.ok(sectorVerifier.includes(url), "Missing aggregate-feed exclusion: " + url);
  assert.match(sectorVerifier, /deferred_aggregate_feed_records/);
  assert.match(sectorVerifier, /Aggregate export\/list URLs remain in discovery/);
});

check("sector source verifier refreshes stale verified and unverified rows with compare-and-set", () => {
  assert.match(sectorVerifier, /\.select\("id,title,source_url,source_name,source_verified,/);
  assert.match(sectorVerifier, /\.in\("source_verified", \[false, true\]\)/);
  assert.match(sectorVerifier, /shouldRefreshSectorOpportunityStatus/);
  assert.match(sectorVerifier, /current_status_method/);
  assert.match(sectorVerifier, /genericStatusStillOwns/);
  assert.match(sectorVerifier, /toIsoTimestamp/);
  assert.match(sectorVerifier, /published_at/);
  // Every optimistic-concurrency predicate must be present on the same update query.
  // A stale read must not overwrite another verifier's source or current-status decision.
  assert.match(sectorVerifier, /\.eq\("id", row\.id\)/);
  assert.match(sectorVerifier, /\.eq\("organization_id", ORG_ID\)/);
  assert.match(sectorVerifier, /\.eq\("source_verified", Boolean\(row\.source_verified\)\)/);
  assert.match(sectorVerifier, /row\.current_status_verification == null[\s\S]*?\.is\("current_status_verification", null\)[\s\S]*?\.eq\("current_status_verification", row\.current_status_verification\)/);
  assert.match(sectorVerifier, /row\.current_status_checked_at == null[\s\S]*?\.is\("current_status_checked_at", null\)[\s\S]*?\.eq\("current_status_checked_at", row\.current_status_checked_at\)/);
  assert.match(sectorVerifier, /\.select\("id"\)\.maybeSingle\(\)/);
  assert.match(sectorVerifier, /const runStatus = error \|\| httpStatus === null \? "failed" : !updatedOpportunity \? "partial"/);
  assert.match(sectorVerifier, /p_status: runStatus/);
  assert.match(sectorVerifier, /outcome: error \? "database_update_failed" : !updatedOpportunity \? "concurrent_verification_changed"/);
  assert.match(sectorVerifier, /!updatedOpportunity[\s\S]*?this stale result was not applied/);
  assert.match(sectorVerifier, /perSourceRunLimit = 2/);
  assert.match(sectorVerifier, /current_status_verified_open/);
  assert.match(sectorVerifier, /current_status_verified_not_open/);
  assert.match(sectorVerifier, /maybeSingle/);
  assert.match(sectorVerifier, /concurrent_verification_changed/);
  assert.match(sectorVerifier, /!updatedOpportunity/);
});

check("generic page text is diagnostic only; source-specific adapters own current status", () => {
  assert.match(sectorVerifier, /classifySectorOpportunityCurrentStatus/);
  assert.match(sectorVerifier, /current_status_checked_at/);
  assert.match(sectorVerifier, /current_status_evidence/);
  assert.ok(sectorStatusEvidence.includes('verification: "unverified"'));
  assert.ok(sectorStatusEvidence.includes("isLegacyGenericVerified"));
  assert.ok(sectorStatusEvidence.includes("SECTOR_STATUS_FRESHNESS_MS"));
  assert.ok(sectorStatusEvidence.includes("SECTOR_STATUS_RETRY_BACKOFF_MS"));
  assert.ok(sectorStatusEvidence.includes("source-specific record-level status adapter is required"));
  assert.ok(sectorVerifier.includes("Generic page text is diagnostic only"));
});
check("CanadaBuys is verified only against its official government source domain", () => {
  assert.ok(sectorVerifier.includes('"canadabuys": ["canadabuys.canada.ca"]'));
  assert.match(sectorVerifier, /normalizedPage\.includes\(normalizedTitle\)/);
  assert.match(sectorVerifier, /titleMatch/);
  assert.match(sectorVerifier, /assertScheduledSourceAllowed/);
  assert.match(sectorVerifier, /sector_source_runs/);
  assert.match(sectorVerifier, /const concurrency = 1/);
  assert.match(sectorVerifier, /selectedSourceCounts\.get\(sourceKey\)/);
  assert.match(sectorVerifier, /perSourceRunLimit = 2/);
  assert.match(sectorVerifier, /closureSignals/);
  assert.match(sectorVerifier, /classifySectorOpportunityCurrentStatus/);
  assert.match(sectorVerifier, /canUpdateCurrentStatus/);
  assert.match(sectorVerifier, /current_status_checked_at/);
});

const canadaBuysReconcile = read("supabase/functions/velora-canadabuys-official-reconcile/index.ts");
const canadaBuysConnector = read("supabase/functions/velora-canadabuys-csv-connector/index.ts");
const canadaBuysRightsUtils = read("supabase/functions/velora-canadabuys-csv-connector/csv-utils.ts");
check("CanadaBuys legacy reconciler is blocked and the replacement gates its single fetch on source rights", () => {
  assert.doesNotMatch(canadaBuysReconcile, /\bfetch\s*\(/);
  assert.match(canadaBuysReconcile, /blocked_legacy_endpoint/);
  assert.match(canadaBuysReconcile, /external_fetch_performed:\s*false/);
  assert.match(canadaBuysConnector, /assertSourceRightsAndClaim\(db\)/);
  assert.match(canadaBuysConnector, /evaluateCanadaBuysSourceRights\(intake,registry,CSV_URL\)/);
  assert.ok(canadaBuysConnector.indexOf("assertSourceRightsAndClaim(db)") < canadaBuysConnector.indexOf("const dataset=await fetchDataset()"));
  assert.match(canadaBuysRightsUtils, /CANADABUYS_REQUIRED_ACTIONS/);
  assert.match(canadaBuysRightsUtils, /CANADABUYS_REQUIRED_FIELDS/);
});

const canadaBuysQueueRefresh = read("supabase/migrations/20261223202503_refresh_canadabuys_triage_tasks_from_verified_open_source.sql");
check("CanadaBuys triage queue refresh only releases current verified-open records", () => {
  assert.match(canadaBuysQueueRefresh, /current_status_verification = 'verified_open'/);
  assert.match(canadaBuysQueueRefresh, /current_status_checked_at >= now\(\) - interval '7 days'/);
  assert.match(canadaBuysQueueRefresh, /WAITING_FOR_OFFICIAL_CANADABUYS_OPEN_STATUS/);
  assert.match(canadaBuysQueueRefresh, /REVOKE ALL ON FUNCTION/);
  assert.match(canadaBuysQueueRefresh, /GRANT EXECUTE ON FUNCTION[\s\S]*TO service_role/);
});

const worldBankScheduled = read("supabase/functions/velora-scheduled-worldbank-discovery/index.ts");
check("World Bank procurement discovery uses the public Procurement Notices API envelope and current field names", () => {
  assert.match(worldBankScheduled, /https:\/\/search\.worldbank\.org\/api\/v2\/procnotices/);
  assert.match(worldBankScheduled, /payload\.procnotices/);
  assert.match(worldBankScheduled, /payload\.total/);
  assert.doesNotMatch(worldBankScheduled, /probeResponse|probeRaw|probe\.total/);
  assert.equal((worldBankScheduled.match(/await fetch\(API_BASE\+/g) || []).length, 1);
  assert.match(worldBankScheduled, /submission_deadline_date/);
  assert.match(worldBankScheduled, /project_ctry_name/);
  assert.match(worldBankScheduled, /noticedate/);
  assert.match(worldBankScheduled, /procurement-detail/);
  assert.doesNotMatch(worldBankScheduled, /datacatalogapi\.worldbank\.org\/dexapps\/fone\/api\/apiservice/);
});


check("operations dashboard reads preparation metrics through a membership-scoped aggregate RPC, not direct RLS-blocked job rows", () => {
  assert.match(preparationMetricsMigration, /security definer/i);
  assert.match(preparationMetricsMigration, /set search_path to ''/i);
  assert.match(preparationMetricsMigration, /auth\.uid\(\)/);
  assert.match(preparationMetricsMigration, /public\.organization_members/);
  assert.match(preparationMetricsMigration, /revoke all on function public\.velora_get_preparation_queue_metrics\(uuid\) from public, anon/i);
  assert.match(preparationMetricsMigration, /grant execute on function public\.velora_get_preparation_queue_metrics\(uuid\) to authenticated/i);
  assert.match(globalOperations, /db\.rpc\('velora_get_preparation_queue_metrics'/);
  assert.doesNotMatch(globalOperations, /db\.from\('application_preparation_jobs'\)/);
});


check("operations health distinguishes enabled healthy sources from disabled healthy registry entries", () => {
  assert.match(globalOperations, /health_status','healthy'\]\],\['eq',\['enabled',true\]\]/);
  assert.match(globalOperations, /select\('enabled,health_status'\)/);
  assert.match(globalOperations, /Enabled '\+enabledSources\.length/);
});


check("authenticated global discovery endpoints allow only Velora production, GitHub Pages, and project preview origins", () => {
  for (const source of [worldBankSearchFunction, tedSearchFunction]) {
    assert.match(source, /https:\/\/velora-intelligence-site\.vercel\.app/);
    assert.match(source, /https:\/\/velora-intelligence-site\.netlify\.app/);
    assert.match(source, /isAllowedOrigin\(origin\)/);
    assert.doesNotMatch(source, /Access-Control-Allow-Origin": "\*"/);
  }
});
check("manual World Bank sweep uses the current Procurement Notices API fields and official notice detail URL", () => {
  assert.match(worldBankSearchFunction, /srt", "noticedate"/);
  assert.match(worldBankSearchFunction, /procurement_method_name/);
  assert.match(globalSweep, /procurement-detail/);
  assert.match(globalSweep, /noticedate/);
  assert.match(globalSweep, /contact_organization/);
});


check("global procurement sweep includes the full core sector catalogue themes", () => {
  assert.ok(globalSweep.includes('value="energy oil gas renewables"'));
  assert.ok(globalSweep.includes('value="public procurement"'));
  assert.ok(globalSweep.includes('value="hospitality tourism travel"'));
});


check("proposal studio persists CRM-linked drafts without sending or signing", () => {
  assert.match(commercialProposalsMigration, /enable row level security/i);
  assert.match(commercialProposalsMigration, /created_by = auth\.uid\(\)/i);
  assert.match(commercialProposalsMigration, /public\.organization_members/);
  assert.match(commercialProposalsMigration, /status = 'draft'/i);
  assert.match(commercialProposalsMigration, /grant select, insert, update on public\.commercial_proposals to authenticated/i);
  assert.doesNotMatch(commercialProposalsMigration, /grant .* delete/i);
  assert.match(proposalStudio, /db\.from\('commercial_proposals'\)/);
  assert.match(proposalStudio, /It has not been sent/);
  assert.match(globalSalesProspecting, /prospect_id:x\.id/);
  assert.match(commercialSalesPipeline, /proposal-quotation-studio\.html/);
});


check("security cleanup removes only redundant SELECT policies and duplicate index while indexing queue and proposal foreign keys", () => {
  assert.match(securityCleanupMigration, /drop policy if exists "org members can view revenue channels"/i);
  assert.match(securityCleanupMigration, /drop policy if exists "org members can view revenue pipeline"/i);
  assert.match(securityCleanupMigration, /drop policy if exists "org members can view service offers"/i);
  assert.match(securityCleanupMigration, /drop index if exists public\.job_applications_org_source_opportunity_uidx/i);
  assert.match(securityCleanupMigration, /application_preparation_jobs_application_id_idx/);
  assert.match(securityCleanupMigration, /commercial_proposals_created_by_idx/);
});


check("commercial proposal RLS policies evaluate auth.uid once per statement", () => {
  assert.match(proposalRlsOptimizationMigration, /select auth\.uid\(\)/i);
  assert.doesNotMatch(proposalRlsOptimizationMigration, /user_id = auth\.uid\(\)/i);
});



check("scheduled application preparation checks a service-role-only profile gate before providers and claims", () => {
  assert.match(scheduledPreparer, /rpc\("velora_application_preparation_is_enabled"\)/);
  assert.match(scheduledPreparer, /preparationEnabled !== true[\s\S]*?paused: true[\s\S]*?claimed: 0/);
  assert.match(scheduledPreparer, /VELORA_APPLICATION_PREPARATION_PAUSED/);
  assert.ok(scheduledPreparer.indexOf('db.rpc("velora_application_preparation_is_enabled")') < scheduledPreparer.indexOf('Deno.env.get("GROQ_API_KEY")'));
  assert.ok(scheduledPreparer.indexOf('db.rpc("velora_application_preparation_is_enabled")') < scheduledPreparer.indexOf('db.rpc("velora_claim_application_preparation_jobs"'));
  assert.match(preparationGateMigration, /security definer/i);
  assert.match(preparationGateMigration, /set search_path to ''/i);
  assert.match(preparationGateMigration, /revoke all on function public\.velora_application_preparation_is_enabled\(\) from public, anon, authenticated/i);
  assert.match(preparationGateMigration, /grant execute on function public\.velora_application_preparation_is_enabled\(\) to service_role/i);
});

const authPage = read("auth.html");
check("password reset redirects to the current deployment origin", () => {
  const resetStart = authPage.indexOf("document.getElementById('reset')");
  const resetEnd = authPage.indexOf("document.getElementById('create-org')", resetStart);
  assert.ok(resetStart >= 0 && resetEnd > resetStart, "password reset handler must exist");
  const resetHandler = authPage.slice(resetStart, resetEnd);
  assert.match(resetHandler, /redirectTo:\s*new URL\('auth\.html',\s*location\.href\)\.href/);
  assert.doesNotMatch(resetHandler, /odorhenry002\.github\.io/);
});


const corsHelper = read("supabase/functions/_shared/velora-cors.ts");
const corsProtectedFunctions = [
  "supabase/functions/velora-send-client-invite/index.ts",
  "supabase/functions/velora-automation-approval/index.ts",
  "supabase/functions/velora-portfolio-draft/index.ts",
  "supabase/functions/store-admin-ops/index.ts",
  "supabase/functions/velora-link-existing-client/index.ts",
  "supabase/functions/velora-delivery-update/index.ts",
  "supabase/functions/funding-discovery/index.ts",
  "supabase/functions/freelance-discovery/index.ts",
  "supabase/functions/velora-submission-agent-queue/index.ts",
  "supabase/functions/velora-browser-agent-queue/index.ts",
  "supabase/functions/velora-browser-application-package/index.ts",
  "supabase/functions/store-digital-delivery/index.ts",
  "supabase/functions/velora-task-queue-control/index.ts",
  "supabase/functions/velora-supplier-candidate-promote/index.ts",
  "supabase/functions/velora-discovery-dispatcher/index.ts",
  "supabase/functions/velora-supplier-evidence-capture/index.ts",
  "supabase/functions/velora-application-preparer/index.ts",
  "supabase/functions/velora-browser-application-package/index.ts",
];
check("shared CORS helper allows only exact canonical origins and uses no wildcard", () => {
  assert.match(corsHelper, /https:\/\/velora-intelligence-site\.vercel\.app/);
  assert.match(corsHelper, /https:\/\/odorhenry002\.github\.io/);
  assert.match(corsHelper, /https:\/\/velora-intelligence-site\.netlify\.app/);
  assert.match(corsHelper, /isAllowedVeloraOrigin/);
  assert.match(corsHelper, /: "null"/);
  assert.doesNotMatch(corsHelper, /Access-Control-Allow-Origin["']?\s*:\s*["']\*["']/);
});
check("all production browser Edge Functions reject missing and untrusted origins", () => {
  for (const path of corsProtectedFunctions) {
    const source = read(path);
    assert.match(source, /isAllowedVeloraOrigin\((?:origin|requestOrigin)\)/, path + " must enforce the shared allowlist");
    assert.match(source, /veloraCorsHeaders\(/, path + " must return origin-aware CORS headers");
    assert.doesNotMatch(source, /Access-Control-Allow-Origin["']?\s*:\s*["']\*["']/);
  }
  const preparer = read("supabase/functions/velora-application-preparer/index.ts");
  assert.doesNotMatch(preparer, /if \(requestOrigin &&/);
  const browserPackage = read("supabase/functions/velora-browser-application-package/index.ts");
  assert.doesNotMatch(browserPackage, /allowedOrigins\.has\(origin\) \? origin : "https:\/\/odorhenry002\.github\.io"/);
});
check("customer invitation redirects follow the exact approved request origin", () => {
  const invite = read("supabase/functions/velora-send-client-invite/index.ts");
  assert.match(invite, /const pagesBasePath = origin === "https:\/\/odorhenry002\.github\.io" \? "\/velora-intelligence-site" : ""/);
  assert.match(invite, /new URL\(pagesBasePath \+ "\/customer-portal\.html", origin\)\.href/);
});

check("AfDB procurement links enforce an exact hostname or true subdomain boundary", () => {
  const afdb = read("supabase/functions/velora-afdb-procurement-import/index.ts");
  assert.match(afdb, /host\s*===\s*"afdb\.org"\s*\|\|\s*host\.endsWith\("\.afdb\.org"\)/);
  assert.doesNotMatch(afdb, /hostname\.toLowerCase\(\)\.endsWith\("afdb\.org"\)/);
  assert.match(afdb, /u\.protocol\s*===\s*"https:"/);
});

const platformConnection = read("supabase/functions/velora-platform-connection/index.ts");
check("platform connection source restored with canonical Vercel CORS and server-side workspace authorization", () => {
  assert.match(platformConnection, /https:\/\/velora-intelligence-site\.vercel\.app/);
  assert.match(platformConnection, /https:\/\/velora-intelligence-site-org\.vercel\.app/);
  assert.match(platformConnection, /https:\/\/velora-intelligence-org\.github\.io/);
  assert.match(platformConnection, /VELORA_ACCOUNT_CENTRE_URL.*platform-connections\.html/);
  assert.doesNotMatch(platformConnection, /account-centre\.html/);
  assert.match(platformConnection, /async function authenticated\(req:Request,db:any\)/);
  assert.match(platformConnection, /await assertWorkspace\(db,org,user\.id\)/);
  assert.match(platformConnection, /state_hash/);
  assert.match(platformConnection, /code_verifier/);
  assert.match(platformConnection, /consumed_at/);
  assert.match(platformConnection, /velora_read_platform_oauth_tokens/);
  assert.match(platformConnection, /velora_revoke_platform_oauth_tokens/);
});

console.log("Velora source contract checks passed: " + checks.length);
for (const name of checks) console.log("PASS " + name);

const canadaBuysCsvUtils = read("supabase/functions/velora-canadabuys-official-reconcile/csv-utils.ts");
const canadaBuysNoticeMigration = read("supabase/migrations/20270101130000_canadabuys_notice_url_evidence.sql");
check("CanadaBuys tender notice URLs require exact HTTPS authority and follow reference/title matching", () => {
  assert.match(canadaBuysCsvUtils, /url\.hostname\.toLowerCase\(\)!=="canadabuys\.canada\.ca"/);
  assert.match(canadaBuysCsvUtils, /url\.username\|\|url\.password/);
  assert.match(canadaBuysCsvUtils, /notice_url:match\.url/);
  assert.match(canadaBuysNoticeMigration, /canada_buys_notice_url/);
  assert.match(canadaBuysNoticeMigration, /incoming\.notice_url ~\* '\^https:\/\/canadabuys\[\.\]canada\[\.\]ca\/\[\^\?#\]\+'/);
  assert.match(canadaBuysNoticeMigration, /ELSE so\.current_status_verification/);
  assert.match(canadaBuysNoticeMigration, /WHEN incoming\.is_open IS NULL THEN so\.current_status_checked_at/);
  assert.match(canadaBuysNoticeMigration, /REVOKE ALL ON FUNCTION/);
  assert.match(canadaBuysNoticeMigration, /GRANT EXECUTE ON FUNCTION[\s\S]*TO service_role/);
});
