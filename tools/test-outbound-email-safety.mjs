import test from "node:test";
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";

const cases = [
  ["automatic sender", "supabase/functions/velora-email-auto-sender/index.ts"],
  ["manual dispatcher", "supabase/functions/velora-action-dispatcher/index.ts"],
];

for (const [name, path] of cases) {
  test(name + " checks suppression/live prospect safety before Gmail send", async () => {
    const source = await readFile(path, "utf8");
    assert.match(source, /import\s*\{[^}]*\b(?:checkAndClaimEmailAction|claimAndSendEmailAction|checkOutboundRecipientSafety|sendWithOutboundSafety)\b/s);
    const guardCandidates = ["await claimAndSendEmailAction(", "await checkAndClaimEmailAction(", "await checkOutboundRecipientSafety(", "await sendWithOutboundSafety("].map(value => source.indexOf(value)).filter(value => value >= 0);
    const guard = guardCandidates.length ? Math.min(...guardCandidates) : -1;
    if (name === "automatic sender") {
      assert.match(source, /await checkOutboundRecipientSafety\(/, "automatic route must check live suppression and prospect safety");
      assert.match(source, /db\.rpc\("velora_claim_auto_email_action"/, "automatic route must atomically claim only server-authorized queued actions");
      assert.match(source, /if\(!safety\.ok\)/, "automatic route must stop when live recipient safety fails");
      assert.match(source, /claimed!==true/, "automatic route must stop when trusted authorization or daily-cap claim fails");
    }
    const providerSend = source.indexOf("https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
    assert.ok(guard >= 0, "safety guard must be present");
    assert.ok(providerSend > guard, "provider callback must be declared after the safety wrapper");
    if (source.includes("sendWithOutboundSafety") || source.includes("claimAndSendEmailAction")) {
      assert.match(source, /if\(!guardedSend\.ok\)/, "blocked safety result must be handled");
      if (name === "manual dispatcher") {
        const blockedAt = source.indexOf("if(!guardedSend.ok)");
        const blockedEnd = source.indexOf("\n   }", blockedAt);
        assert.ok(blockedAt >= 0 && blockedEnd > blockedAt, "manual blocked branch must be present");
        assert.ok(source.slice(blockedAt, blockedEnd).includes("return json(req,409,"), "manual route must return conflict when blocked");
      } else {
        assert.match(source, /if\(!guardedSend\.ok\)[\s\S]*?continue;/, "automatic sender must skip a blocked item");
        assert.match(source, /status:"held"/, "automatic sender must hold a blocked item");
      }
    } else {
      assert.match(source, /if\(!safety\.ok\)/, "failed safety result must be handled before sending");
    }
  });
}

test("prospect approval migration fails closed when required fields are null", async () => {
  const migration = await readFile("supabase/migrations/20261224235000_velora_email_suppressions.sql", "utf8");
  assert.match(migration, /new\.verification_status is distinct from 'verified'/i);
  assert.match(migration, /new\.contact_basis is distinct from 'public_business_contact'/i);
});

test("unmatched Gmail delivery notices enter a review queue without suppressing recipients", async () => {
  const monitor = await readFile("supabase/functions/velora-email-reply-monitor/index.ts", "utf8");
  const migration = await readFile("supabase/migrations/20261224235000_velora_email_suppressions.sql", "utf8");
  const start = monitor.indexOf("async function scanDeliveryNotifications");
  const end = monitor.indexOf("async function accessToken", start);
  assert.ok(start >= 0 && end > start, "delivery scan function must be present");
  const scanner = monitor.slice(start, end);
  assert.match(scanner, /users\/me\/messages\?q=/);
  assert.match(scanner, /velora_email_delivery_review/);
  assert.match(scanner, /automatic_suppression:\s*false/);
  assert.match(scanner, /result\.more_available = Boolean\(pageToken\)/);
  assert.doesNotMatch(scanner, /velora_record_email_suppression/);
  assert.match(migration, /create table if not exists public\.velora_email_delivery_review/i);
  assert.match(migration, /revoke all on table public\.velora_email_delivery_review from public, anon, authenticated/i);
});


test("manual dispatcher restores approval only for pre-provider OAuth failure and quarantines uncertain provider outcomes", async () => {
  const source = await readFile("supabase/functions/velora-action-dispatcher/index.ts", "utf8");
  const claim = source.indexOf("await claimAndSendEmailAction(");
  const gate = claim;
  const provider = source.indexOf("https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
  assert.ok(claim >= 0 && provider > claim, "manual route must run the shared safety-and-claim gate before the provider callback");
  assert.match(source, /kind==="oauth_error"[\s\S]*?status:"approved"/, "OAuth failure before Gmail send may safely restore approval");
  assert.match(source, /kind==="provider_error"[\s\S]*?status:"send_uncertain"/, "provider failure must enter send_uncertain");
  assert.match(source, /db\.rpc\("velora_finalize_action_email_send",\{[\s\S]*?p_provider_message_id:sent\.id/, "provider acceptance must be finalized through the trusted atomic RPC with Gmail's message ID");
  assert.match(source, /finalizeError\|\|!result[\s\S]*?status:"send_uncertain"/, "failed finalization after provider acceptance must remain quarantined");
  assert.doesNotMatch(source, /status:"executed",executed_at:/, "the dispatcher must not perform a non-atomic client-side success update");
  assert.doesNotMatch(source, /kind==="provider_error"[\s\S]{0,500}status:"approved"/, "provider failure must never reset to approved");
});

test("automatic sender quarantines all post-send-start failures and never retries them as queued", async () => {
  const source = await readFile("supabase/functions/velora-email-auto-sender/index.ts", "utf8");
  const claim = source.indexOf('db.rpc("velora_claim_auto_email_action"');
  const sendStarted = source.indexOf("sendStarted=true;");
  const provider = source.indexOf("https://gmail.googleapis.com/gmail/v1/users/me/messages/send");
  assert.ok(claim >= 0 && sendStarted > claim && provider > sendStarted, "automatic action must be trusted-claimed before provider call");
  assert.match(source, /if\(classifyProviderOutcome\(response\.ok,\s*data\?\.id\) !== "accepted"\)[\s\S]*?status:"send_uncertain"/, "provider response without confirmed acceptance and message ID must be quarantined");
  assert.match(source, /status:"send_uncertain",result:diagnostic[\s\S]*?\.eq\("id",action\.id\)\.eq\("status","sending"\)/, "provider uncertainty transition must only update the claimed sending row");
  assert.match(source, /status:classifySendFailure\(sendStarted\)/, "exceptions must use the shared pre-send versus post-send classifier");
  assert.match(source, /db\.rpc\("velora_finalize_auto_email_send"/, "accepted scheduled sends must use the transactional action/audit finalizer");
  assert.doesNotMatch(source, /category==="job_application"/, "scheduled sender must not retain a job-application send path");
  const reconciliation = await readFile("supabase/functions/_shared/outbound-email-reconciliation.test.ts", "utf8");
  assert.match(reconciliation, /post-send-start exceptions are quarantined/);
  assert.match(reconciliation, /pre-send exceptions are held/);
  assert.match(source, /\.eq\("status","sending"\)/, "final state update must only affect the claimed sending row");
  assert.doesNotMatch(source, /status:sendStarted\?"queued"/, "uncertain sends must not be requeued automatically");
});


test("automatic sender uses executable uncertainty classifiers and review-only reconciliation helpers", async () => {
  const source = await readFile("supabase/functions/velora-email-auto-sender/index.ts", "utf8");
  const helper = await readFile("supabase/functions/_shared/outbound-email-reconciliation.ts", "utf8");
  const tests = await readFile("supabase/functions/_shared/outbound-email-reconciliation.test.ts", "utf8");
  assert.match(source, /classifySendFailure/);
  assert.match(source, /classifyProviderOutcome\(response\.ok,\s*data\?\.id\)/);
  assert.match(helper, /status:\s*"review_candidate"/);
  assert.match(helper, /status:\s*"ambiguous"/);
  assert.match(helper, /never changes action state or authorizes a retry/i);
  assert.match(tests, /post-send-start exceptions are quarantined/);
  assert.match(tests, /multiple matching sent messages ambiguous/);
  assert.match(tests, /rejects wrong recipient, wrong subject and out-of-window/);
});


test("manual dispatcher atomically finalizes Gmail acceptance and its audit event", async () => {
  const source = await readFile("supabase/functions/velora-action-dispatcher/index.ts", "utf8");
  const migration = await readFile("supabase/migrations/20261226180000_harden_action_approval_and_audit.sql", "utf8");
  assert.match(source, /db\.rpc\("velora_finalize_action_email_send"/,
    "manual dispatcher must use the atomic database finalizer");
  assert.match(source, /finalizeError[\s\S]*?status:"send_uncertain"/,
    "unconfirmed finalization must remain quarantined");
  assert.match(source, /Do not retry; reconcile the Sent mailbox and action record/,
    "diagnostic must explicitly prohibit retry");
  assert.match(migration, /create or replace function public\.velora_finalize_action_email_send/);
  assert.match(migration, /insert into public\.velora_action_audit[\s\S]*?'email_sent'/,
    "the email_sent audit event must be written inside the same database function");
  assert.match(migration, /end;\s*\$function\$;/,
    "the PL/pgSQL function must use a valid dollar-quoted body");
  assert.match(migration, /grant execute on function public\.velora_finalize_action_email_send\(uuid,text,text,uuid\)\s+to service_role/i);
});

test("uncertain Gmail reconciliation is evidence-only and never promotes action state", async () => {
  const monitor = await readFile("supabase/functions/velora-email-reply-monitor/index.ts", "utf8");
  const start = monitor.indexOf("for (const action of uncertainActions || [])");
  const end = monitor.indexOf("const summary =", start);
  assert.ok(start >= 0 && end > start, "uncertain-action reconciliation block must exist");
  const block = monitor.slice(start, end);
  assert.match(block, /reconciliation\.review_candidates\+\+/);
  assert.doesNotMatch(block, /\.update\s*\(|\.insert\s*\(|\.upsert\s*\(|\.rpc\s*\(/,
    "Sent-mail matching must not mutate action, application, audit, or prospect records");
  assert.doesNotMatch(block, /status:\s*["']executed["']/,
    "a Gmail Sent match is not permission to mark the action executed");
  assert.doesNotMatch(block, /provider_acceptance_reconciled:\s*true/);
});


test("read-only Gmail reconciliation endpoint is owner-authenticated and cannot mutate or send", async () => {
  const route = await readFile("supabase/functions/_shared/email-reconciliation-review-handler.ts", "utf8");


  assert.ok(route.includes("replace(/^Bearer" + String.fromCharCode(92) + "s+/i, \"\")"), "Bearer prefix must be stripped using a whitespace matcher");
  assert.ok(route.includes(".replace(/[" + String.fromCharCode(92) + "r" + String.fromCharCode(92) + "n]/g, \" \").replace(/" + String.fromCharCode(92) + "s+/g, \" \").trim()"), "subject header normalization must collapse CR/LF and whitespace");
  assert.match(route, /auth\.getUser\(bearer\)/);
  assert.match(route, /organization\.owner_id !== authData\.user\.id/);
  const ownerCheck = route.indexOf("organization.owner_id !== authData.user.id");
  const actionStatusCheck = route.indexOf('action.status !== "send_uncertain"');
  assert.ok(ownerCheck >= 0 && actionStatusCheck > ownerCheck, "workspace ownership must be checked before revealing action status");
  assert.match(route, /status === 204 \? null/);
  assert.match(route, /signal: AbortSignal\.timeout\(15000\)/);

  assert.match(route, /connection\.scopes\.includes\("https:\/\/www\.googleapis\.com\/auth\/gmail\.readonly"\)/);
  assert.match(route, /buildSentMailboxQuery/);
  assert.match(route, /findSentMessageForReview/);
  assert.match(route, /action_status_unchanged: true/);
  assert.doesNotMatch(route, /\.update\s*\(|\.insert\s*\(|\.upsert\s*\(|\.rpc\s*\(/,
    "reconciliation review must not write to Supabase");
  assert.doesNotMatch(route, /messages\/send|status:\s*["']executed["']/,
    "reconciliation review must never send or promote an action");
});

test("manual dispatcher CORS is restricted to known Velora origins", async () => {
  const source = await readFile("supabase/functions/velora-action-dispatcher/index.ts", "utf8");
  assert.match(source, /const ALLOWED_ORIGINS = new Set/);
  assert.match(source, /Origin not allowed/);
  assert.doesNotMatch(source, /Access-Control-Allow-Origin["']\s*:\s*["']\*["']/);
  assert.match(source, /if\(origin&&!ALLOWED_ORIGINS\.has\(origin\)\)/);
});

test("negotiation history failures are reported after confirmed send without retry", async () => {
  const source = await readFile("supabase/functions/velora-action-dispatcher/index.ts", "utf8");
  const finalizer = source.indexOf('db.rpc("velora_finalize_action_email_send"');
  const history = source.indexOf('db.from("velora_negotiation_threads").upsert');
  const response = source.indexOf("negotiationHistoryWarning?");
  assert.ok(finalizer >= 0 && history > finalizer && response > history,
    "negotiation history must be written only after atomic send finalization");
  assert.match(source, /error:threadError/);
  assert.match(source, /error:messageError/);
  assert.match(source, /Do not resend; reconcile the conversation history manually/);
  assert.match(source, /ok:true,result,\.\.\.\(negotiationHistoryWarning\?/,
    "history persistence failure must be returned as a warning, not a send failure");
});


test("automatic sender requires immutable enqueue authorization, atomic daily cap and transactional audit finalization", async () => {
  const source = await readFile("supabase/functions/velora-email-auto-sender/index.ts", "utf8");
  const migration = await readFile("supabase/migrations/20261226180000_harden_action_approval_and_audit.sql", "utf8");
  assert.match(source, /db\.rpc\("velora_claim_auto_email_action"/);
  assert.match(source, /db\.rpc\("velora_finalize_auto_email_send"/);
  assert.match(source, /event_type","email_auto_sent"/);
  assert.match(migration, /create table if not exists public\.velora_auto_email_authorizations/);
  assert.match(migration, /create or replace function public\.velora_authorize_auto_email_action/);
  assert.match(migration, /content_digest text not null/);
  assert.match(migration, /pg_advisory_xact_lock/);
  assert.match(migration, /create or replace function public\.velora_claim_auto_email_action/);
  assert.match(migration, /create or replace function public\.velora_finalize_auto_email_send/);
  assert.match(migration, /'email_auto_sent'/);
});


test("trusted business outreach producer is secret-gated and queue-only", async () => {
  const worker = await readFile("supabase/functions/velora-business-outreach-enqueue/index.ts", "utf8");
  const migration = await readFile("supabase/migrations/20261226190000_trusted_business_outreach_enqueue.sql", "utf8");
  assert.match(worker, /VELORA_OUTREACH_ENQUEUE_SECRET/);
  assert.match(worker, /x-velora-outreach-enqueue-secret/);
  assert.match(worker, /equalSecret/);
  assert.match(worker, /velora_enqueue_trusted_business_outreach_batch/);
  assert.doesNotMatch(worker, /gmail\.googleapis\.com\/gmail\/v1\/users\/me\/messages\/send/);
  assert.doesNotMatch(worker, /velora_claim_auto_email_action/);
  assert.match(migration, /Only the workspace owner may verify or approve contact-critical prospect fields/);
  assert.match(migration, /velora_auto_email_enqueue_one_initial_per_prospect/);
  assert.match(migration, /prospect_verified', true/);
  assert.match(migration, /email_auto_enqueued/);
  assert.match(migration, /never sends email/i);
});
